-- SPDX-License-Identifier: MIT
-- The Last Broadcast: looks at the player once a second and keeps the memory with the world.
-- Does nothing in a save that isn't playing the story.

local SC = LivingFellows
SC.Broadcast = SC.Broadcast or {}
local B = SC.Broadcast
local Memory = SC.BroadcastMemory

B.KEY = "LF_LastBroadcastV1"
local LOOK_MS = 1000
local store, doc, lookAt, placeOf, placeWords

local function U() return SC.GameplayUtil end
local function call(object, method, ...)
    if object == nil then return nil end
    return (select(1, U().call(object, method, ...)))
end

local function saved()
    if store then return store end
    if not ModData or type(ModData.getOrCreate) ~= "function" then return nil end
    -- Only a save that has the story owns the table. Asking must not create it elsewhere.
    if type(ModData.exists) == "function" and not ModData.exists(B.KEY) then return nil end
    local raw = ModData.getOrCreate(B.KEY)
    if type(raw) ~= "table" or raw.active ~= true then return nil end
    store, doc = raw, Memory.clean(raw.memory)
    return store
end

function B.isActive() return saved() ~= nil end

-- Called once, when the story is chosen for a new game. gentle: played
-- without the ending in which Marla takes her own life.
function B.begin(gentle)
    if saved() then return true end
    local raw = ModData.getOrCreate(B.KEY)
    raw.version, raw.active, raw.memory = 1, true, Memory.new()
    raw.gentle = gentle == true
    store, doc = nil, nil
    return saved() ~= nil
end

local function keep()
    -- What the player is doing this minute isn't saved. A reload starts that minute again.
    store.memory = { version = 1, moments = doc.moments, told = doc.told, home = doc.home }
end

local function clock()
    local time = type(getGameTime) == "function" and getGameTime() or nil
    local age, tod = tonumber(call(time, "getWorldAgeHours")), tonumber(call(time, "getTimeOfDay"))
    if not age or not tod or age ~= age or tod ~= tod then return nil end
    return age, tod
end

-- The voice tells of the town. The station is where Marla sits listening.
local function station(def)
    local at = SC.BroadcastStudio and SC.BroadcastStudio.player
    local x, y, x2, y2 = tonumber(call(def, "getX")), tonumber(call(def, "getY")), tonumber(call(def, "getX2")), tonumber(call(def, "getY2"))
    return at ~= nil and x ~= nil and y ~= nil and x2 ~= nil and y2 ~= nil and at.x >= x and at.x < x2 and at.y >= y and at.y < y2
end

local function place(actor)
    local square = call(actor, "getCurrentSquare")
    local building = square and call(square, "getBuilding")
    if not building then return nil end
    if building == placeOf then return placeWords end
    local def = call(building, "getDef") or building
    local found = not station(def) and SC.ExpeditionPlaces.describeBuilding(def) or nil
    placeOf = building
    placeWords = found and { id = found.id, noun = Memory.noun(found.rooms), street = Memory.street(found.street) } or nil
    return placeWords
end

local function wounds(actor)
    local damage = call(actor, "getBodyDamage")
    local parts = damage and call(damage, "getBodyParts")
    local size = parts and tonumber(call(parts, "size"))
    if not size then return nil end
    local count = 0
    for index = 0, math.min(size, 32) - 1 do
        local part = call(parts, "get", index)
        if part and (call(part, "bitten") == true or call(part, "scratched") == true or call(part, "isCut") == true
            or call(part, "isDeepWounded") == true or (tonumber(call(part, "getFractureTime")) or 0) > 0) then count = count + 1 end
    end
    return count
end

function B.look(actor)
    local age, tod = clock()
    local x, y = U().position(actor)
    if not doc or not age or not x or not y then return false end
    Memory.observe(doc, { age = age, tod = tod, x = x, y = y, place = place(actor),
        chasers = tonumber(call(call(actor, "getStats"), "getNumChasingZombies")) or 0,
        wounds = wounds(actor), asleep = call(actor, "isAsleep") == true })
    keep()
    return true
end

function B.pulse(actor, now)
    if not saved() or not actor or U().isDead(actor) then return false end
    if lookAt and now >= lookAt and now - lookAt < LOOK_MS then return false end
    lookAt = now
    return B.look(actor)
end

-- People the player knew. kind: met, died or left. The caller knows that it is true.
function B.note(kind, name, actor)
    local age, tod = clock()
    if not saved() or not age then return false end
    local row = Memory.note(doc, kind, { age = age, tod = tod, name = name, place = actor and place(actor) or nil })
    keep()
    return row ~= nil
end

function B.message(clarity)
    local age = clock()
    if not saved() or not age then return nil, "story_not_chosen" end
    local message, reason = Memory.compose(doc, age, clarity)
    keep()
    return message, reason
end

function B.isGentle() return saved() ~= nil and store.gentle == true end

-- What the story itself remembers (SCBroadcastMarla), saved with the world.
function B.story()
    if not saved() then return nil end
    if type(store.story) ~= "table" then store.story = {} end
    return store.story
end

function B.memory() return saved() and doc or nil end

function B.reset() store, doc, lookAt, placeOf, placeWords = nil, nil, nil, nil, nil end

return B
