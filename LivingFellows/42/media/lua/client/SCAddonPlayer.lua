-- SPDX-License-Identifier: MIT
-- API 1.4 player helpers for add-on encounters (Q5d): a short thought above
-- the local player, and safe wounds that cannot kill. SCApiPlayer checks
-- the add-on first.
local SC = LivingFellows
local Player = {}
SC.AddonPlayer = Player

local function U() return SC.GameplayUtil end

local THOUGHT_BYTES = 189
-- The game's thought text stays up about 4 s (haloDispTime 128): one at a
-- time across add-ons, and 10 s between one add-on's thoughts.
local ON_SCREEN_MS, THOUGHT_GAP_MS = 5000, 10000
local WOUNDS_MAX, HEALTH_FLOOR = 2, 50
-- The game drains overall health from bleeding only at the worst bleeding
-- moodle: four bleeding parts, or a bleeding neck. A call never leaves more
-- than two parts bleeding, and the neck takes no laceration.
local BLEEDING_MAX = 2
-- Pain is the game's stiffness (0 to 100), raised to at least this.
local STIFFNESS = 40
local PARTS = {
    Hand_L = true, Hand_R = true, ForeArm_L = true, ForeArm_R = true, UpperArm_L = true, UpperArm_R = true,
    Torso_Upper = true, Torso_Lower = true, Head = true, Neck = true, Groin = true,
    UpperLeg_L = true, UpperLeg_R = true, LowerLeg_L = true, LowerLeg_R = true, Foot_L = true, Foot_R = true,
}
local WOUNDS = { scratch = true, laceration = true, pain = true }
local rules = {
    wounds = "must be a list of 1 to 2 wounds",
    wound = "must be a plain table with part and wound",
    part = "must be one of the game's body part names, such as Hand_L",
    kind = "must be scratch, laceration or pain",
    neck = "a neck wound may be a scratch or pain",
    twice = "may name each body part once",
}

-- Session only: when the last thought went up, and each add-on's last.
local shownAt, lastByOwner = nil, {}

local function localPlayer()
    if type(getSpecificPlayer) ~= "function" then return nil end
    local okay, player = pcall(getSpecificPlayer, 0)
    if okay then return player end
end

function Player.livePlayer()
    local player = localPlayer()
    if not player or U().isDead(player) or U().isSleeping(player) then return nil end
    return player
end

-- Returns a copy (plain text or { translate = key }) or nil, rule.
function Player.checkThought(text)
    local copied, _, rule = SC.AddonText.copy(text, THOUGHT_BYTES)
    if copied == nil then return nil, rule end
    return copied
end

-- The game's halo text reads [col=...] tags; an add-on's line shows as written.
-- Without a colour the halo draws green, the game's colour for gains such as a
-- skill level, so a thought is white, with the game's own grey separator.
local SEPARATOR = "[col=175,175,175], [/]"
local function plain(text)
    return (string.gsub(string.gsub(text, "%[", "("), "%]", ")"))
end

local function showThought(owner, copied, inScene)
    local now = U().nowMs()
    if shownAt and now - shownAt < ON_SCREEN_MS then return nil, "think_cooldown" end
    local last = lastByOwner[owner]
    if not inScene and last and now - last < THOUGHT_GAP_MS then return nil, "think_cooldown" end
    local player = Player.livePlayer()
    if not player then return nil, "player_unavailable" end
    local line = SC.AddonText.resolve(copied, THOUGHT_BYTES)
    local halo = type(_G) == "table" and rawget(_G, "HaloTextHelper") or nil
    if not line or not halo or type(halo.addText) ~= "function" then return nil, "api_unavailable" end
    if not pcall(halo.addText, player, plain(line), SEPARATOR, 255, 255, 255) then return nil, "api_unavailable" end
    shownAt, lastByOwner[owner] = now, now
    return true, line
end

function Player.think(owner, text)
    local copied, rule = Player.checkThought(text)
    if not copied then return nil, "think_invalid", "text", rule end
    local accepted, result = showThought(owner, copied, false)
    if accepted then return true end
    return nil, result
end

function Player.sceneThought(owner, copied)
    return showThought(owner, copied, true)
end

-- Returns a detached list of { part, wound } or nil, path, rule.
local function checkWounds(wounds)
    if type(wounds) ~= "table" or getmetatable(wounds) ~= nil then return nil, "wounds", rules.wounds end
    local count = #wounds
    for key in pairs(wounds) do
        if type(key) ~= "number" or key < 1 or key > count or key % 1 ~= 0 then
            return nil, "wounds", rules.wounds
        end
    end
    if count < 1 or count > WOUNDS_MAX then return nil, "wounds", rules.wounds end
    for index = 1, count do
        if wounds[index] == nil then return nil, "wounds", rules.wounds end
    end
    local list, seen = {}, {}
    for index = 1, count do
        local path, entry = "wounds[" .. index .. "]", wounds[index]
        if type(entry) ~= "table" or getmetatable(entry) ~= nil then return nil, path, rules.wound end
        for key in pairs(entry) do
            if key ~= "part" and key ~= "wound" then return nil, path, rules.wound end
        end
        if type(entry.part) ~= "string" or not PARTS[entry.part] then return nil, path .. ".part", rules.part end
        if type(entry.wound) ~= "string" or not WOUNDS[entry.wound] then return nil, path .. ".wound", rules.kind end
        if entry.part == "Neck" and entry.wound == "laceration" then return nil, path .. ".wound", rules.neck end
        if seen[entry.part] then return nil, path .. ".part", rules.twice end
        seen[entry.part] = true
        list[index] = { part = entry.part, wound = entry.wound }
    end
    return list
end

local function bodyPart(damage, name)
    local types = type(_G) == "table" and rawget(_G, "BodyPartType") or nil
    local partType = types and types[name]
    if partType == nil then return nil end
    local part = U().call(damage, "getBodyPart", partType)
    return part
end

local function number(value)
    return type(value) == "number" and value or nil
end

function Player.hurt(owner, wounds)
    local list, path, rule = checkWounds(wounds)
    if not list then return nil, "hurt_invalid", path, rule end
    local player = localPlayer()
    if not player or U().isDead(player) then return nil, "player_unavailable" end
    local damage = U().call(player, "getBodyDamage")
    local health = damage and number((U().call(damage, "getOverallBodyHealth")))
    local bleeding = damage and number((U().call(damage, "getNumPartsBleeding")))
    if not health or not bleeding then return nil, "api_unavailable" end
    if health < HEALTH_FLOOR then return nil, "player_too_hurt" end
    local parts = {}
    for index, entry in ipairs(list) do
        local part = bodyPart(damage, entry.part)
        if not part then return nil, "api_unavailable" end
        parts[index] = part
        if entry.wound == "laceration" and U().call(part, "bleeding") ~= true then bleeding = bleeding + 1 end
    end
    if bleeding > BLEEDING_MAX then return nil, "player_too_hurt" end
    -- The game's own wound calls, with zombie infection forced off.
    local applied = true
    for index, entry in ipairs(list) do
        local part, okay = parts[index], nil
        if entry.wound == "scratch" then
            okay = select(2, U().call(part, "setScratched", true, true))
        elseif entry.wound == "laceration" then
            okay = select(2, U().call(part, "setCut", true, true))
        else
            local stiffness = number((U().call(part, "getStiffness"))) or 0
            okay = select(2, U().call(part, "setStiffness", math.max(stiffness, STIFFNESS)))
        end
        applied = applied and okay == true
    end
    if not applied then return nil, "api_unavailable" end
    return true
end

function Player.dropOwner(owner)
    lastByOwner[owner] = nil
end

function Player.reset()
    shownAt, lastByOwner = nil, {}
end

return Player
