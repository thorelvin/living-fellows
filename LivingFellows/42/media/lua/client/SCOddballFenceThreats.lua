-- SPDX-License-Identifier: MIT
-- Only the encounter's native barriers and its one-time zombie spawn are owned.
local SC = LivingFellows
local Threats = {}
SC.OddballFenceThreats = Threats

local CLAIM = "lfFencedRescueProtection"
local COUNT = 3
local GATE_DURABILITY = 1000000
local PANEL_DURABILITY = 30000

local function U() return SC.GameplayUtil end

local function barriers(layout, includeCleanup)
    local rows, seen = {}, {}
    local function add(object, gate)
        if not object or seen[object] then return end
        seen[object] = true
        rows[#rows + 1] = { object = object, gate = gate }
    end
    add(layout.gate, true)
    for _, gate in ipairs(layout.gates or {}) do add(gate, true) end
    for _, panel in ipairs(layout.panels or {}) do add(panel, false) end
    if includeCleanup then
        for _, object in ipairs(layout.cleanup or {}) do add(object, false) end
    end
    return rows
end

local function conditionMethods(kind)
    if kind == "health" then return "getHealth", "setHealth" end
    if kind == "damage" then return "getDamage", "Damage" end
end

local function writeCondition(object, getter, setter, current, target)
    if type(current) ~= "number" then return false end
    if current == target then return true end
    -- Stock map panels expose an exact signed adjustment through Damage(float).
    -- Its implementation subtracts one condition point per ten units. The
    -- short-only setter is unavailable to Kahlua's numbers.
    local value = setter == "Damage" and (current - target) * 10 or target
    U().call(object, setter, value)
    return select(1, U().call(object, getter)) == target
end

local function stateOf(row, groupId)
    local object = row.object
    local data = U().modData(object)
    if not data then return nil end
    local kind = (U().hasMethod(object, "getHealth") and "health" or "damage")
    local getter, setter = conditionMethods(kind)
    local value, read = U().call(object, getter)
    if not read or type(value) ~= "number" or value < 1
        or not U().hasMethod(object, setter) then return nil end

    local saved = data[CLAIM]
    if saved ~= nil and (type(saved) ~= "table" or saved.groupId ~= groupId
        or saved.kind ~= kind or type(saved.value) ~= "number"
        or saved.value < 1) then return nil end
    local locked, keyLocked
    if row.gate then
        local open, readOpen = U().call(object, "IsOpen")
        local readLock, readKey
        locked, readLock = U().call(object, "isLocked")
        keyLocked, readKey = U().call(object, "isLockedByKey")
        if not readOpen or open ~= false or not readLock or not readKey
            or not U().hasMethod(object, "setIsLocked")
            or not U().hasMethod(object, "setLockedByKey") then return nil end
    end

    row.data, row.getter, row.setter = data, getter, setter
    row.current, row.locked, row.keyLocked = value, locked, keyLocked
    row.saved = saved or { groupId = groupId, kind = kind, value = value,
        locked = locked, keyLocked = keyLocked }
    return row
end

function Threats.protect(layout, groupId)
    if type(layout) ~= "table" or not layout.gate or layout.opening
        or type(groupId) ~= "string" then return false, "fence_layout_unavailable" end
    local rows = barriers(layout)
    -- Check all of the live objects before changing any one of them.
    for _, row in ipairs(rows) do
        if not stateOf(row, groupId) then return false, "fence_barrier_unavailable" end
    end
    for _, row in ipairs(rows) do
        local object = row.object
        row.data[CLAIM] = row.saved
        -- A reserve survives the gate's native hits between pulses and keeps
        -- the original thump target available. Native dismantling removes
        -- the object directly and is independent of this durability.
        local floor = row.saved.kind == "health" and GATE_DURABILITY or PANEL_DURABILITY
        if row.current < floor
            and not writeCondition(object, row.getter, row.setter, row.current, floor) then
            return false, "fence_durability_rejected"
        end
        if row.gate and (not row.locked or not row.keyLocked) then
            U().call(object, "setLockedByKey", true, false)
            if select(1, U().call(object, "isLocked")) ~= true
                or select(1, U().call(object, "isLockedByKey")) ~= true then
                return false, "fence_lock_rejected"
            end
        end
    end
    return true, "fence_protected"
end

function Threats.release(layout, groupId)
    if type(layout) ~= "table" or type(groupId) ~= "string" then return false end
    local released = true
    for _, row in ipairs(barriers(layout, true)) do
        local object = row.object
        local data = U().modData(object)
        local saved = data and data[CLAIM]
        if type(saved) == "table" and saved.groupId == groupId then
            local getter, setter = conditionMethods(saved.kind)
            if setter and type(saved.value) == "number" and saved.value > 0 then
                local current = select(1, U().call(object, getter))
                local restored = writeCondition(object, getter, setter, current, saved.value)
                if type(saved.locked) == "boolean"
                    and select(1, U().call(object, "IsOpen")) == false then
                    U().call(object, "setLockedByKey", saved.keyLocked == true, false)
                    U().call(object, "setIsLocked", saved.locked)
                    restored = restored
                        and select(1, U().call(object, "isLocked")) == saved.locked
                        and select(1, U().call(object, "isLockedByKey")) == saved.keyLocked
                end
                if restored then data[CLAIM] = nil else released = false end
            else
                released = false
            end
        end
    end
    return released
end

function Threats.spawn(group, layout)
    local story = group and group.oddball
    local count = story and (story.fenceSpawnCount or 0)
    if count == COUNT then return true, "fence_zombies_already_spawned" end
    if type(count) ~= "number" or count < 0 or count > COUNT or count ~= math.floor(count)
        or type(addZombiesInOutfit) ~= "function" or not SC.NativeList
        or type(layout) ~= "table" or type(layout.zombieSquares) ~= "table"
        or #layout.zombieSquares ~= COUNT then return false, "fence_spawn_unavailable" end

    for index = count + 1, COUNT do
        local x, y, z = U().position(layout.zombieSquares[index])
        if not x or not y or not z then return false, "fence_spawn_square_unavailable" end
        local called, zombies = pcall(addZombiesInOutfit, x, y, z, 1, nil, 50)
        local zombie = called and zombies and SC.NativeList.get(zombies, 0)
        if not zombie then return false, "fence_zombie_spawn_failed" end

        -- Save each successful placement at once. Retry only an unplaced
        -- slot, including after reload or when an earlier zombie was killed.
        story.fenceSpawnCount = index
        local data = U().modData(zombie)
        if data then
            data.lfFencedRescueGroupId = group.id
            data.lfFencedRescueIndex = index
        end
    end
    return true, "fence_zombies_spawned"
end

return Threats
