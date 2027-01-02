-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows
if not SC.OrderContract and type(require) == "function" then require "SCOrderContract" end
local OrderContract = SC.OrderContract
if not SC.OrderRegistry and type(require) == "function" then require "SCOrderRegistry" end
if not SC.GameplayUtil and type(require) == "function" then pcall(require, "SCGameplayUtil") end
if not SC.Positioning and type(require) == "function" then pcall(require, "SCPositioning") end
if not SC.Relationship and type(require) == "function" then pcall(require, "SCRelationship") end
if not SC.Personality and type(require) == "function" then pcall(require, "SCPersonality") end
if not SC.PersonalItems and type(require) == "function" then pcall(require, "SCPersonalItems") end
if not SC.Objectives and type(require) == "function" then pcall(require, "SCObjectives") end
if not SC.Journal and type(require) == "function" then pcall(require, "SCJournal") end
if not SC.BaseLife and type(require) == "function" then pcall(require, "SCBaseLife") end
if not SC.BaseWork and type(require) == "function" then pcall(require, "SCBaseWork") end
if not SC.ForceEntry and type(require) == "function" then pcall(require, "SCForceEntry") end
if not SC.GuardPost and type(require) == "function" then require "SCGuardPost" end
if not SC.StableValue and type(require) == "function" then pcall(require, "SCStableValue") end

SC.Commands = SC.Commands or {}
local Commands = SC.Commands
local states = setmetatable({}, { __mode = "k" })
-- An order changes the live state and may still roll back; relationship
-- reports for that actor wait for the order to commit.
local relationshipHeld = setmetatable({}, { __mode = "k" })
-- Inventory inspection borrows control of one companion without changing the
-- saved order. Keeping this outside command state prevents an autosave/persist
-- while the pane is open from turning a temporary hold into a permanent Stay.
local temporaryStays = setmetatable({}, { __mode = "k" })
-- A short, transient hand-back transaction, serviced only by this actor's
-- ordinary decision tick. It never changes the saved order before release.
local pendingBaseOrders = setmetatable({}, { __mode = "k" })
local temporaryStaySerial = 0

local function U()
    return SC.GameplayUtil
end

local followDistances = { [1] = true, [2] = true, [3] = true, [5] = true, [8] = true }
local moveModes = { copy = true, walk = true, sneak = true, jog = true }
local combatModes = { aggressive = true, defensive = true, passive = true }
local weaponPriorities = { best = true, melee = true, firearm = true, quiet = true }
local combatDoctrines = {
    stealth = true,
    close_defense = true,
    ranged_support = true,
    weapons_free = true,
}
local workModes = { auto = true, idle = true, craft = true }
local internalWorkModes = { auto = true, idle = true, craft = true, build = true }
local targetedWorkKinds = { barricade = true, remove_barricade = true, dismantle = true, force_open = true }
local groupStaging = false
local groupCurrentPlan = nil
local copyCommandState

local copyLimits = {
    profile = { maxDepth = 3, maxEntries = 64 },
    memories = { maxDepth = 5, maxEntries = 8192 },
    background = { maxDepth = 4, maxEntries = 128 },
    -- Preserve the existing care budget alongside bounded medical receipts.
    care = { maxDepth = 4, maxEntries = 512 },
    reveals = { maxDepth = 4, maxEntries = 128 },
    ritual = { maxDepth = 5, maxEntries = 96 },
    tales = { maxDepth = 5, maxEntries = 256 },
    flavor = { maxDepth = 3, maxEntries = 128 },
    objectives = { maxDepth = 6, maxEntries = 512 },
    possessions = { maxDepth = 6, maxEntries = 256 },
    downtime = { maxDepth = 4, maxEntries = 128 },
    downtimeFacts = { maxDepth = 5, maxEntries = 4096 },
    summary = { maxDepth = 2, maxEntries = 64 },
}

local function strictCopy(value, limit, path)
    if not SC.StableValue or type(SC.StableValue.copyStrict) ~= "function" then
        return nil, "stable copy unavailable at " .. tostring(path or "$.commands")
    end
    return SC.StableValue.copyStrict(value, {
        maxDepth = limit.maxDepth,
        maxEntries = limit.maxEntries,
        path = path or "$.commands",
    })
end

local function requiredCopy(value, limit, path)
    local copied, reason = strictCopy(value, limit, path)
    if reason ~= nil then error(reason) end
    return copied
end

local stableDataKeys = {
    "SC_Recruited", "SC_PlayerAttackProtected", "SC_FactionId", "SC_FactionRole", "SC_Order", "SC_FollowDistance", "SC_Scavenge", "SC_AllowOverload", "SC_MoveMode", "SC_MoveModeVersion",
    "SC_RideWithPlayer", "SC_CombatMode", "SC_CombatDoctrine", "SC_WeaponPriority", "SC_HoldFire",
    "SC_Group", "SC_Trust", "SC_Folk", "SC_FolkFacts", "SC_FormerBandit", "SC_HouseholdRefugee",
    "SC_RefugeeLeaveHour",
    "SC_Personality",
    "SC_Bond", "SC_Morale", "SC_Stress", "SC_TimeTogetherMs",
    "SC_CommandSerial", "SC_LastDowntime", "SC_AnchorX", "SC_AnchorY", "SC_AnchorZ", "SC_GuardSide",
    "SC_WorkMode", "SC_WorkX", "SC_WorkY", "SC_WorkZ", "SC_WorkObjectIndex",
    "SC_WorkObjectId", "SC_WorkObjectSignature",
    "SC_WorkInitialPlanks",
    "SC_WorkBaseJobId", "SC_WorkKind", "SC_WorkBarricadeSide", "SC_WorkForceEntry",
    "SC_ReturnOrder", "SC_ReturnWorkMode",
}

local stableEntryKeys = {
    "recruited", "factionId", "factionRole", "factionLeader", "order", "followDistance", "scavenge", "allowOverload", "rideWithPlayer",
    "moveMode", "moveModeVersion", "combatMode", "combatDoctrine", "holdFire", "weaponPriority", "group", "trust", "bond", "morale", "stress",
    "timeTogetherMs", "memories", "background", "care", "reveals", "ritual", "tales", "flavor", "lastDowntime", "state",
    "personalityProfile", "objectives", "possessions", "formerBandit", "householdRefugee", "refugeeLeaveHour",
    "workMode", "workTarget", "returnOrder", "returnWorkMode", "guardSide",
}

local function migratedDoctrine(explicit, combatMode, weaponPriority, holdFire)
    if combatDoctrines[explicit] then return explicit end
    if holdFire == true or combatMode == "passive" or weaponPriority == "quiet" then
        return "stealth"
    end
    if combatMode == "aggressive" then return "weapons_free" end
    if weaponPriority == "firearm" then return "ranged_support" end
    return "close_defense"
end

local function applyDoctrine(state, doctrine)
    if not combatDoctrines[doctrine] then return false end
    state.combatDoctrine = doctrine
    if doctrine == "stealth" then
        state.combatMode = "passive"
    elseif doctrine == "ranged_support" then
        state.combatMode = "defensive"
    elseif doctrine == "weapons_free" then
        state.combatMode = "aggressive"
    else
        state.combatMode = "defensive"
    end
    return true
end

local function rawModData(actor)
    local data, ok = U().call(actor, "getModData")
    if ok and type(data) == "table" then return data end
    return nil
end

-- Native Hit reads this small, derived marker before the engine can emit a
-- weapon-hit event or apply damage. Keep it tied to the relationship state;
-- the separate user option is synchronized directly with SCBridge.
local function playerAttackProtected(actor, state)
    if type(state) ~= "table" or state.recruited ~= true
        or state.factionId ~= nil then return false end
    local care = type(state.care) == "table" and state.care or nil
    -- A post-conflict ceasefire is conditional: another player hit resumes the
    -- fight to the death, so that survivor must remain hittable.
    if care and (care.playerHostile == true or care.playerCeasefire == true) then
        return false
    end
    if SC.BaseLife and type(SC.BaseLife.restriction) == "function" then
        local id = U().idOf(actor)
        if id ~= nil then
            local ok, restriction = pcall(SC.BaseLife.restriction, id)
            if ok and restriction == "exiled" then return false end
        end
    end
    return true
end

local function syncPlayerAttackProtection(actor, state)
    local data = rawModData(actor)
    if data then data.SC_PlayerAttackProtected = playerAttackProtected(actor, state) end
    return data and data.SC_PlayerAttackProtected == true or false
end

local function teamDoctrineForPlayer(player)
    local data = rawModData(player)
    local value = type(data) == "table" and data.SC_TeamCombatDoctrine or nil
    if combatDoctrines[value] then return value end
    return SC.Config and U().config("defaultCombatDoctrine")
end

local function teamFollowFanOutForPlayer(player)
    local data = rawModData(player)
    return type(data) == "table" and data.SC_TeamFollowFanOut == true
end

-- A survivor joins the team scavenging when safe unless the configured
-- default says otherwise. As a neutral it carried scavenge=false, and the
-- registry default only fills a missing value, so joining has to apply it.
local function recruitScavengeDefault()
    return U().config("defaultScavenge")
end

local function storeTeamDoctrine(player, doctrine)
    if not combatDoctrines[doctrine] then return false, "invalid_combat_doctrine" end
    local data = rawModData(player)
    if type(data) ~= "table" then return false, "player_mod_data_unavailable" end
    data.SC_TeamCombatDoctrine = doctrine
    return true
end

local function valueFrom(source, names, fallback)
    if type(source) == "table" then
        for _, name in ipairs(names) do
            if source[name] ~= nil then return source[name] end
        end
    end
    return fallback
end

-- A saved world hour: finite and not negative.
local function refugeeHour(value)
    if type(value) == "number" and value == value and value >= 0 and value < math.huge then return value end
end

local function snapshotState(actor, entry)
    local utility = U()
    local data = rawModData(actor)
    local persisted = type(entry) == "table" and type(entry.state) == "table"
        and entry.state or {}
    local persistedOrder = type(persisted.order) == "table" and persisted.order
        or (type(entry) == "table" and type(entry.order) == "table" and entry.order or {})
    local persistedPersonality = type(persisted.personality) == "table"
        and persisted.personality
        or (type(entry) == "table" and type(entry.personality) == "table"
            and entry.personality or {})
    local persistedDowntime = type(persisted.downtime) == "table" and persisted.downtime
        or (type(entry) == "table" and type(entry.downtime) == "table" and entry.downtime or {})
    local persistedObjectives = type(persisted.objectives) == "table" and persisted.objectives
        or (type(entry) == "table" and type(entry.objectives) == "table" and entry.objectives or {})
    local persistedPossessions = type(persisted.possessions) == "table" and persisted.possessions
        or (type(entry) == "table" and type(entry.possessions) == "table" and entry.possessions or {})
    local stableProfile = requiredCopy(valueFrom(entry, { "personalityProfile" },
        persistedPersonality.profile or {}), copyLimits.profile,
        "$.commands.personalityProfile") or {}
    local stableMemories = requiredCopy(valueFrom(entry, { "memories" },
        valueFrom(data, { "SC_Memories" }, persistedPersonality.memories or {})),
        copyLimits.memories, "$.commands.memories") or {}
    local stableBackground = requiredCopy(valueFrom(entry, { "background" },
        persistedPersonality.background), copyLimits.background,
        "$.commands.background")
    local stableCare = requiredCopy(valueFrom(entry, { "care" }, persistedPersonality.care),
        copyLimits.care, "$.commands.care")
    local stableReveals = requiredCopy(valueFrom(entry, { "reveals" },
        persistedPersonality.reveals), copyLimits.reveals, "$.commands.reveals")
    local stableRitual = requiredCopy(valueFrom(entry, { "ritual" },
        persistedPersonality.ritual), copyLimits.ritual, "$.commands.ritual")
    local stableTales = requiredCopy(valueFrom(entry, { "tales" },
        persistedPersonality.tales), copyLimits.tales, "$.commands.tales")
    local stableFlavor = requiredCopy(valueFrom(entry, { "flavor" },
        persistedPersonality.flavor), copyLimits.flavor, "$.commands.flavor")
    local stableObjectives = requiredCopy(persistedObjectives, copyLimits.objectives,
        "$.commands.objectives") or {}
    local stablePossessions = requiredCopy(persistedPossessions, copyLimits.possessions,
        "$.commands.possessions") or {}
    local stableLastDowntime = requiredCopy(valueFrom(entry, { "lastDowntime" },
        valueFrom(data, { "SC_LastDowntime" }, persistedDowntime.lastCompleted)),
        copyLimits.downtime, "$.commands.lastDowntime")
    local flatOrder = type(entry) == "table" and type(entry.order) == "string"
        and entry.order or nil
    local flatPersonality = type(entry) == "table" and type(entry.personality) == "string"
        and entry.personality or nil
    -- Registry membership means that we own the actor; it does not mean that
    -- the player recruited them. An explicit record is authoritative during
    -- spawn/restore, including an explicit false value.
    local recruited = valueFrom(entry, { "recruited", "isRecruited" }, nil)
    if recruited == nil then
        recruited = valueFrom(data, { "SC_Recruited" }, false)
    end
    local defaultOrder = recruited and "follow" or "wander"
    local folkService = SC.FolkIdentity
    local folk = folkService and folkService.savedId(
        valueFrom(data, { "SC_Folk" }, valueFrom(entry, { "folk" }, persisted.folk)))
    local folkFacts = folkService and folkService.savedFacts(folk,
        valueFrom(data, { "SC_FolkFacts" }, valueFrom(entry, { "folkFacts" }, persisted.folkFacts)))
    local state = {
        recruited = recruited == true,
        folk = folk,
        folkFacts = folkFacts,
        formerBandit = SC.BanditCaptivity and SC.BanditCaptivity.savedFacts(
            valueFrom(entry, { "formerBandit" },
                valueFrom(data, { "SC_FormerBandit" }, persisted.formerBandit))),
        householdRefugee = recruited ~= true and valueFrom(entry, { "householdRefugee" },
            valueFrom(data, { "SC_HouseholdRefugee" }, persisted.householdRefugee)) == true or nil,
        refugeeLeaveHour = recruited ~= true and refugeeHour(valueFrom(entry, { "refugeeLeaveHour" },
            valueFrom(data, { "SC_RefugeeLeaveHour" }, persisted.refugeeLeaveHour))) or nil,
        factionId = type(entry) == "table" and entry.factionId
            or type(data) == "table" and data.SC_FactionId or nil,
        factionRole = type(entry) == "table" and entry.factionRole
            or type(data) == "table" and data.SC_FactionRole or nil,
        order = valueFrom(data, { "SC_Order" }, flatOrder or persistedOrder.current or defaultOrder),
        followDistance = tonumber(valueFrom(data, { "SC_FollowDistance" },
            valueFrom(entry, { "followDistance" }, persistedOrder.followDistance
                or utility.config("followDistance")))) or 3,
        scavenge = valueFrom(data, { "SC_Scavenge" },
            valueFrom(entry, { "scavenge" }, persistedOrder.scavenge == true)) == true,
        allowOverload = valueFrom(data, { "SC_AllowOverload" },
            valueFrom(entry, { "allowOverload" }, persistedOrder.allowOverload == true)) == true,
        rideWithPlayer = valueFrom(data, { "SC_RideWithPlayer" },
            valueFrom(entry, { "rideWithPlayer" }, persistedOrder.rideWithPlayer ~= false)) ~= false,
        followCarSqlId = tonumber(valueFrom(data, { "SC_FollowCarSqlId" },
            valueFrom(entry, { "followCarSqlId" }, persistedOrder.followCarSqlId))),
        workMode = valueFrom(data, { "SC_WorkMode" },
            valueFrom(entry, { "workMode" }, persistedOrder.workMode or "auto")),
        moveMode = valueFrom(data, { "SC_MoveMode" },
            valueFrom(entry, { "moveMode" }, persistedOrder.movementMode
                or (recruited and "copy" or "walk"))),
        moveModeVersion = tonumber(valueFrom(data, { "SC_MoveModeVersion" },
            valueFrom(entry, { "moveModeVersion" }, persistedOrder.movementModeVersion))) or 0,
        combatMode = valueFrom(data, { "SC_CombatMode" },
            valueFrom(entry, { "combatMode", "combatStance" },
                persistedOrder.combatStance or "defensive")),
        combatDoctrine = valueFrom(data, { "SC_CombatDoctrine" },
            valueFrom(entry, { "combatDoctrine" }, persistedOrder.combatDoctrine)),
        weaponPriority = valueFrom(data, { "SC_WeaponPriority" },
            valueFrom(entry, { "weaponPriority" }, persistedOrder.weaponPriority or "best")),
        holdFire = valueFrom(data, { "SC_HoldFire" },
            valueFrom(entry, { "holdFire" }, persistedOrder.holdFire == true)) == true,
        group = valueFrom(data, { "SC_Group" }, valueFrom(entry, { "group" }, persisted.group)),
        personality = valueFrom(data, { "SC_Personality" },
            flatPersonality or persistedPersonality.archetype or "steady"),
        personalityProfile = stableProfile,
        trust = tonumber(valueFrom(data, { "SC_Trust" },
            valueFrom(entry, { "trust" }, persistedPersonality.trust or 0))) or 0,
        bond = tonumber(valueFrom(data, { "SC_Bond" },
            valueFrom(entry, { "bond" }, persistedPersonality.bond or 0))) or 0,
        morale = tonumber(valueFrom(data, { "SC_Morale" },
            valueFrom(entry, { "morale" }, persistedPersonality.morale or 55))) or 55,
        stress = tonumber(valueFrom(data, { "SC_Stress" },
            valueFrom(entry, { "stress" }, persistedPersonality.stress or 12))) or 12,
        memories = stableMemories,
        background = stableBackground,
        care = stableCare,
        reveals = stableReveals,
        ritual = stableRitual,
        tales = stableTales,
        flavor = stableFlavor,
        timeTogetherMs = tonumber(valueFrom(data, { "SC_TimeTogetherMs" },
            valueFrom(entry, { "timeTogetherMs" }, persistedPersonality.timeTogetherMs or 0))) or 0,
        lastEncouragedAt = tonumber(persistedPersonality.lastEncouragedAt) or 0,
        objectives = stableObjectives,
        possessions = stablePossessions,
        commandSerial = tonumber(valueFrom(data, { "SC_CommandSerial" },
            valueFrom(entry,{"commandSerial"},persistedOrder.commandSerial or 0))) or 0,
        lastDowntime = stableLastDowntime,
        returnOrder = valueFrom(data, { "SC_ReturnOrder" },
            valueFrom(entry, { "returnOrder" }, persistedOrder.returnOrder)),
        returnWorkMode = valueFrom(data, { "SC_ReturnWorkMode" },
            valueFrom(entry, { "returnWorkMode" }, persistedOrder.returnWorkMode)),
    }
    if persistedOrder.addonIntent and SC.OrderRegistry.copyAddonIntent then
        state.addonIntent = SC.OrderRegistry.copyAddonIntent(state.order, persistedOrder.addonIntent, state.commandSerial)
    end
    if not followDistances[state.followDistance] then state.followDistance = 3 end
    -- Version 2 introduces Copy player as the recruited-companion default.
    -- Existing saves have no policy marker, so migrate them once instead of
    -- silently preserving the old implementation default of Walk forever.
    if state.recruited and state.moveModeVersion < 2 then
        state.moveMode = "copy"
    elseif not moveModes[state.moveMode] then
        state.moveMode = state.recruited and "copy" or "walk"
    end
    state.moveModeVersion = 2
    if not combatModes[state.combatMode] then state.combatMode = "defensive" end
    if not weaponPriorities[state.weaponPriority] then state.weaponPriority = "best" end
    state.combatDoctrine = migratedDoctrine(state.combatDoctrine, state.combatMode,
        state.weaponPriority, state.holdFire)
    if not internalWorkModes[state.workMode] then state.workMode = "auto" end
    if not workModes[state.returnWorkMode] then state.returnWorkMode = nil end
    if SC.Relationship and type(SC.Relationship.initialize) == "function" then
        SC.Relationship.initialize(actor, state)
    end
    if SC.Personality and type(SC.Personality.initialize) == "function" then
        state.personalityProfile = SC.Personality.initialize(
            utility.idOf(actor), state.background, state.personalityProfile)
        state.personality = state.personalityProfile.archetype
    end
    local anchorX = valueFrom(data, { "SC_AnchorX" }, nil)
    local anchorY = valueFrom(data, { "SC_AnchorY" }, nil)
    local anchorZ = valueFrom(data, { "SC_AnchorZ" }, nil)
    if type(anchorX) ~= "number" or type(anchorY) ~= "number" then
        -- Restore path: a freshly created actor has no SC_Anchor* mod-data yet, so
        -- fall back to the saved order anchor before defaulting to no post (R2-03).
        local savedAnchor = type(persistedOrder.anchor) == "table" and persistedOrder.anchor or nil
        if savedAnchor and type(savedAnchor.x) == "number" and type(savedAnchor.y) == "number" then
            anchorX, anchorY, anchorZ = savedAnchor.x, savedAnchor.y, savedAnchor.z
        end
    end
    if type(anchorX) == "number" and type(anchorY) == "number" then
        state.anchor = { x = anchorX, y = anchorY, z = anchorZ or 0 }
    end
    state.guardSide = SC.GuardPost.copySide(valueFrom(data, { "SC_GuardSide" },
        valueFrom(entry, { "guardSide" }, persistedOrder.guardSide)))
    local persistedTarget = valueFrom(entry, { "workTarget" }, persistedOrder.workTarget)
    local workX = valueFrom(data, { "SC_WorkX" },
        type(persistedTarget) == "table" and persistedTarget.x or nil)
    local workY = valueFrom(data, { "SC_WorkY" },
        type(persistedTarget) == "table" and persistedTarget.y or nil)
    local workZ = valueFrom(data, { "SC_WorkZ" },
        type(persistedTarget) == "table" and persistedTarget.z or nil)
    local objectIndex = valueFrom(data, { "SC_WorkObjectIndex" },
        type(persistedTarget) == "table" and persistedTarget.objectIndex or nil)
    local objectId = valueFrom(data, { "SC_WorkObjectId" },
        type(persistedTarget) == "table" and persistedTarget.objectId or nil)
    local objectSignature = valueFrom(data, { "SC_WorkObjectSignature" },
        type(persistedTarget) == "table" and persistedTarget.objectSignature or nil)
    local initialPlanks = valueFrom(data, { "SC_WorkInitialPlanks" },
        type(persistedTarget) == "table" and persistedTarget.initialPlanks or 0)
    local baseJobId = valueFrom(data, { "SC_WorkBaseJobId" },
        type(persistedTarget) == "table" and persistedTarget.baseJobId or nil)
    local workKind = valueFrom(data, { "SC_WorkKind" },
        type(persistedTarget) == "table" and persistedTarget.kind or "barricade")
    local barricadeSide = valueFrom(data, { "SC_WorkBarricadeSide" },
        type(persistedTarget) == "table" and persistedTarget.barricadeSide or nil)
    if type(workX) == "number" and type(workY) == "number"
        and tonumber(objectIndex) ~= nil then
        state.workTarget = {
            x = workX,
            y = workY,
            z = tonumber(workZ) or 0,
            objectIndex = math.floor(tonumber(objectIndex)),
            objectId = type(objectId) == "string" and objectId or nil,
            objectSignature = type(objectSignature) == "string" and objectSignature or nil,
            initialPlanks = math.max(0, math.floor(tonumber(initialPlanks) or 0)),
            baseJobId = type(baseJobId) == "string" and baseJobId or nil,
            barricadeSide = barricadeSide == "same" and "same"
                or barricadeSide == "opposite" and "opposite" or nil,
            kind = targetedWorkKinds[workKind] and workKind or "barricade",
            forceEntry = SC.ForceEntry and SC.ForceEntry.copy(valueFrom(data, { "SC_WorkForceEntry" },
                type(persistedTarget) == "table" and persistedTarget.forceEntry or nil)) or nil,
        }
    end
    -- pendingInteraction deliberately remains transient because it contains a
    -- live Java object.  A save made during a door approach therefore restores
    -- the prior stable order instead of leaving an unexecutable `interact` order.
    if state.order == "interact" then
        local returnOrder = state.returnOrder
        if returnOrder ~= "follow" and returnOrder ~= "stay" and returnOrder ~= "guard"
            and returnOrder ~= "base_duty" then returnOrder = "stay" end
        state.order, state.returnOrder = returnOrder, nil
    end
    return state
end

local function initializeCharacterState(actor, state)
    if SC.PersonalItems and type(SC.PersonalItems.ensure) == "function" then
        local possessions, reason = SC.PersonalItems.ensure(actor, state.possessions)
        if not possessions then return false, reason or "personal_item_initialization_failed" end
        state.possessions = possessions
    end
    if SC.Objectives and type(SC.Objectives.initialize) == "function" then
        SC.Objectives.initialize(actor, state)
    end
    return true
end

local function stateFor(actor, entry)
    local state = states[actor]
    if not state then
        if entry == nil and type(SC.Registry) == "table"
            and type(SC.Registry.byId) == "function" then
            local data = rawModData(actor)
            local id = type(data) == "table" and data.SC_Id or nil
            if type(id) == "string" then
                local ok, resolved = pcall(SC.Registry.byId, id)
                if ok then entry = resolved end
            end
        end
        state = snapshotState(actor, entry)
        local initialized, reason = initializeCharacterState(actor, state)
        if not initialized and SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
            SC.Diagnostics.report("character-depth", U().idOf(actor), reason)
        end
        states[actor] = state
        syncPlayerAttackProtection(actor, state)
    end
    return state
end

local function writeStable(actor, entry, state)
    local stableWorkTarget
    if type(state.workTarget) == "table" and type(state.workTarget.x) == "number"
        and type(state.workTarget.y) == "number"
        and tonumber(state.workTarget.objectIndex) ~= nil then
        stableWorkTarget = {
            x = state.workTarget.x,
            y = state.workTarget.y,
            z = tonumber(state.workTarget.z) or 0,
            objectIndex = math.floor(tonumber(state.workTarget.objectIndex)),
            objectId = type(state.workTarget.objectId) == "string"
                and state.workTarget.objectId or nil,
            objectSignature = type(state.workTarget.objectSignature) == "string"
                and state.workTarget.objectSignature or nil,
            initialPlanks = math.max(0,
                math.floor(tonumber(state.workTarget.initialPlanks) or 0)),
            baseJobId = type(state.workTarget.baseJobId) == "string"
                and state.workTarget.baseJobId or nil,
            barricadeSide = state.workTarget.barricadeSide == "same" and "same"
                or state.workTarget.barricadeSide == "opposite" and "opposite" or nil,
            kind = targetedWorkKinds[state.workTarget.kind]
                and state.workTarget.kind or "barricade",
            forceEntry = SC.ForceEntry and SC.ForceEntry.copy(state.workTarget.forceEntry) or nil,
        }
    end
    -- Validate and detach every nested value before touching actor mod-data or
    -- the registry record. A failed copy therefore cannot commit a shortened
    -- objective, possession, or personality document.
    local prior = type(entry) == "table" and type(entry.state) == "table"
        and entry.state or {}
    local priorPersonality = type(prior.personality) == "table"
        and prior.personality or {}
    local priorDowntime = type(prior.downtime) == "table" and prior.downtime or {}
    local stableProfile = requiredCopy(state.personalityProfile or priorPersonality.profile or {},
        copyLimits.profile, "$.commands.personalityProfile") or {}
    local stableMemories = requiredCopy(type(state.memories) == "table" and state.memories
        or priorPersonality.memories or {}, copyLimits.memories,
        "$.commands.memories") or {}
    local stableBackground = requiredCopy(type(state.background) == "table" and state.background
        or priorPersonality.background or {}, copyLimits.background,
        "$.commands.background") or {}
    local stableCare = requiredCopy(type(state.care) == "table" and state.care
        or priorPersonality.care or {}, copyLimits.care, "$.commands.care") or {}
    local stableReveals = requiredCopy(type(state.reveals) == "table" and state.reveals
        or priorPersonality.reveals or {}, copyLimits.reveals,
        "$.commands.reveals") or {}
    local stableRitual = requiredCopy(type(state.ritual) == "table" and state.ritual
        or priorPersonality.ritual, copyLimits.ritual, "$.commands.ritual")
    local stableTales = requiredCopy(type(state.tales) == "table" and state.tales
        or priorPersonality.tales, copyLimits.tales, "$.commands.tales")
    local stableFlavor = requiredCopy(type(state.flavor) == "table" and state.flavor
        or priorPersonality.flavor, copyLimits.flavor, "$.commands.flavor")
    local stableObjectives = requiredCopy(state.objectives or prior.objectives or {},
        copyLimits.objectives, "$.commands.objectives") or {}
    local stablePossessions = requiredCopy(state.possessions or prior.possessions or {},
        copyLimits.possessions, "$.commands.possessions") or {}
    local stableLastDowntime = requiredCopy(state.lastDowntime,
        copyLimits.downtime, "$.commands.lastDowntime")
    local stableDowntimeFacts = requiredCopy(priorDowntime.facts or {},
        copyLimits.downtimeFacts, "$.commands.downtime.facts") or {}
    local data = U().modData(actor)
    if data then
        data.SC_Recruited = state.recruited
        data.SC_Folk = state.folk
        data.SC_FolkFacts = SC.FolkIdentity and SC.FolkIdentity.savedFacts(state.folk, state.folkFacts) or nil
        data.SC_FormerBandit = SC.BanditCaptivity and SC.BanditCaptivity.savedFacts(state.formerBandit) or nil
        data.SC_HouseholdRefugee = state.householdRefugee
        data.SC_RefugeeLeaveHour = state.householdRefugee and state.refugeeLeaveHour or nil
        data.SC_PlayerAttackProtected = playerAttackProtected(actor, state)
        data.SC_FactionId = state.factionId
        data.SC_FactionRole = state.factionRole
        data.SC_Order = state.order
        data.SC_FollowDistance = state.followDistance
        data.SC_Scavenge = state.scavenge
        data.SC_AllowOverload = state.allowOverload
        data.SC_RideWithPlayer = state.rideWithPlayer
        data.SC_FollowCarSqlId = state.followCarSqlId
        data.SC_MoveMode = state.moveMode
        data.SC_MoveModeVersion = state.moveModeVersion
        data.SC_CombatMode = state.combatMode
        data.SC_CombatDoctrine = state.combatDoctrine
        data.SC_WeaponPriority = state.weaponPriority
        data.SC_HoldFire = state.holdFire
        data.SC_Group = state.group
        data.SC_Personality = state.personality
        data.SC_Trust = state.trust
        data.SC_Bond = state.bond
        data.SC_Morale = state.morale
        data.SC_Stress = state.stress
        data.SC_TimeTogetherMs = state.timeTogetherMs
        data.SC_CommandSerial = state.commandSerial
        data.SC_LastDowntime = stableLastDowntime
        data.SC_GuardSide = state.order == "guard" and SC.GuardPost.copySide(state.guardSide) or nil
        data.SC_WorkMode = state.workMode
        data.SC_ReturnOrder = state.returnOrder
        data.SC_ReturnWorkMode = state.returnWorkMode
        if state.anchor then
            data.SC_AnchorX, data.SC_AnchorY, data.SC_AnchorZ = state.anchor.x, state.anchor.y, state.anchor.z
        else
            data.SC_AnchorX, data.SC_AnchorY, data.SC_AnchorZ = nil, nil, nil
        end
        if stableWorkTarget then
            data.SC_WorkX, data.SC_WorkY, data.SC_WorkZ = stableWorkTarget.x,
                stableWorkTarget.y, stableWorkTarget.z
            data.SC_WorkObjectIndex = stableWorkTarget.objectIndex
            data.SC_WorkObjectId = stableWorkTarget.objectId
            data.SC_WorkObjectSignature = stableWorkTarget.objectSignature
            data.SC_WorkInitialPlanks = stableWorkTarget.initialPlanks
            data.SC_WorkBaseJobId = stableWorkTarget.baseJobId
            data.SC_WorkKind = stableWorkTarget.kind
            data.SC_WorkBarricadeSide = stableWorkTarget.barricadeSide
            data.SC_WorkForceEntry = stableWorkTarget.forceEntry
        else
            data.SC_WorkX, data.SC_WorkY, data.SC_WorkZ = nil, nil, nil
            data.SC_WorkObjectIndex = nil
            data.SC_WorkObjectId = nil
            data.SC_WorkObjectSignature = nil
            data.SC_WorkInitialPlanks = nil
            data.SC_WorkBaseJobId = nil
            data.SC_WorkKind = nil
            data.SC_WorkBarricadeSide = nil
            data.SC_WorkForceEntry = nil
        end
    end
    if type(entry) == "table" then
        entry.state = {
            folk = state.folk,
            folkFacts = SC.FolkIdentity and SC.FolkIdentity.savedFacts(state.folk, state.folkFacts) or nil,
            formerBandit = SC.BanditCaptivity and SC.BanditCaptivity.savedFacts(state.formerBandit) or nil,
            householdRefugee = state.householdRefugee,
            refugeeLeaveHour = state.householdRefugee and state.refugeeLeaveHour or nil,
            order = {
                current = state.order,
                commandSerial = state.commandSerial,
                addonIntent = state.addonIntent and SC.OrderRegistry.copyAddonIntent
                    and SC.OrderRegistry.copyAddonIntent(state.order, state.addonIntent, state.commandSerial) or nil,
                followDistance = state.followDistance,
                guardSide = state.order == "guard" and SC.GuardPost.copySide(state.guardSide) or nil,
                scavenge = state.scavenge,
                allowOverload = state.allowOverload,
                rideWithPlayer = state.rideWithPlayer,
                followCarSqlId = state.followCarSqlId,
                movementMode = state.moveMode,
                movementModeVersion = state.moveModeVersion,
                combatStance = state.combatMode,
                combatDoctrine = state.combatDoctrine,
                holdFire = state.holdFire,
                weaponPriority = state.weaponPriority,
                workMode = state.workMode,
                workTarget = stableWorkTarget,
                returnOrder = state.returnOrder,
                returnWorkMode = state.returnWorkMode,
            },
            group = state.group,
            personality = {
                archetype = state.personality,
                profile = stableProfile,
                trust = state.trust,
                bond = state.bond,
                morale = state.morale,
                stress = state.stress,
                memories = stableMemories,
                background = stableBackground,
                care = stableCare,
                reveals = stableReveals,
                ritual = stableRitual,
                tales = stableTales,
                flavor = stableFlavor,
                timeTogetherMs = tonumber(state.timeTogetherMs) or 0,
                lastEncouragedAt = tonumber(state.lastEncouragedAt) or 0,
            },
            objectives = stableObjectives,
            possessions = stablePossessions,
            downtime = {
                lastCompleted = stableLastDowntime,
                facts = stableDowntimeFacts,
                tinLoan = priorDowntime.tinLoan,
                mediaLines = priorDowntime.mediaLines,
                nextPeeHour = priorDowntime.nextPeeHour,
                lastShowerHour = priorDowntime.lastShowerHour,
                smokingHabit = priorDowntime.smokingHabit,
                nextSmokeHour = priorDowntime.nextSmokeHour,
                drinkingHabit = priorDowntime.drinkingHabit,
                nextDrinkHour = priorDowntime.nextDrinkHour,
            },
        }
        entry.recruited = state.recruited
        entry.formerBandit = entry.state.formerBandit
        entry.householdRefugee = entry.state.householdRefugee
        entry.refugeeLeaveHour = entry.state.refugeeLeaveHour
        entry.factionId = state.factionId
        entry.factionRole = state.factionRole
        entry.factionLeader = state.factionId ~= nil and state.factionRole == "leader"
        entry.order = state.order
        entry.followDistance = state.followDistance
        entry.scavenge = state.scavenge
        entry.allowOverload = state.allowOverload
        entry.rideWithPlayer = state.rideWithPlayer
        entry.followCarSqlId = state.followCarSqlId
        entry.moveMode = state.moveMode
        entry.moveModeVersion = state.moveModeVersion
        entry.combatMode = state.combatMode
        entry.combatDoctrine = state.combatDoctrine
        entry.holdFire = state.holdFire
        entry.weaponPriority = state.weaponPriority
        entry.group = state.group
        entry.trust = state.trust
        entry.bond = state.bond
        entry.morale = state.morale
        entry.stress = state.stress
        entry.timeTogetherMs = state.timeTogetherMs
        entry.personalityProfile = stableProfile
        entry.objectives = stableObjectives
        entry.possessions = stablePossessions
        entry.memories = stableMemories
        entry.background = stableBackground
        entry.care = stableCare
        entry.reveals = stableReveals
        entry.ritual = stableRitual
        entry.tales = stableTales
        entry.flavor = stableFlavor
        entry.lastDowntime = stableLastDowntime
        entry.workMode = state.workMode
        entry.workTarget = stableWorkTarget
        entry.returnOrder = state.returnOrder
        entry.returnWorkMode = state.returnWorkMode
    end
end

local function snapshotStorage(actor, entry)
    local snapshot = { data = {}, entry = {} }
    local data = rawModData(actor)
    if type(data) == "table" then
        for _, key in ipairs(stableDataKeys) do
            snapshot.data[key] = { present = rawget(data, key) ~= nil, value = rawget(data, key) }
        end
    end
    if type(entry) == "table" then
        for _, key in ipairs(stableEntryKeys) do
            snapshot.entry[key] = { present = rawget(entry, key) ~= nil, value = rawget(entry, key) }
        end
    end
    return snapshot
end

local function restoreStorage(actor, entry, snapshot)
    local data = rawModData(actor)
    if type(data) == "table" then
        for _, key in ipairs(stableDataKeys) do
            local value = snapshot.data[key]
            if value and value.present then rawset(data, key, value.value)
            else rawset(data, key, nil) end
        end
    end
    if type(entry) == "table" then
        for _, key in ipairs(stableEntryKeys) do
            local value = snapshot.entry[key]
            if value and value.present then rawset(entry, key, value.value)
            else rawset(entry, key, nil) end
        end
    end
end

local function positionTable(value)
    local x, y, z = U().position(value)
    if not x then return nil end
    return { x = x, y = y, z = z or 0, square = U().squareOf(value) }
end

local function sameAnchor(left, right)
    if left == right then return true end
    if type(left) ~= "table" or type(right) ~= "table" then return false end
    return tonumber(left.x) == tonumber(right.x)
        and tonumber(left.y) == tonumber(right.y)
        and tonumber(left.z or 0) == tonumber(right.z or 0)
end

local function temporaryStaySuperseded(actor, state)
    local temporary = temporaryStays[actor]
    if temporary and (state.order ~= temporary.originalOrder
        or not sameAnchor(state.anchor, temporary.originalAnchor)) then
        -- A real movement/order command supersedes the inventory hold. Settings
        -- changes leave the underlying order untouched and therefore keep it.
        temporaryStays[actor] = nil
    end
end

-- What every new order ends: rest and pastimes, work, searching and storage.
local function stopActivity(actor)
    if SC.Downtime and type(SC.Downtime.cancel) == "function" then
        -- With no downtime to stop, cancel returns false without a reason.
        SC.Call.checkedUnless("commands", "command-downtime", false, SC.Downtime.cancel, actor, "command")
    end
    if SC.Decision and type(SC.Decision.cancelWork) == "function" then
        SC.Call.checked("commands", "command-work", SC.Decision.cancelWork, actor, "new_command")
    end
    if SC.Encounter and type(SC.Encounter.cancelScavenge) == "function" then
        SC.Call.checked("commands", "command-scavenge", SC.Encounter.cancelScavenge, actor, "new_command")
    end
    if SC.Logistics and type(SC.Logistics.reset) == "function" then
        pcall(SC.Logistics.reset, actor)
    end
end

local function markCommand(actor, entry, state)
    state.commandSerial = (state.commandSerial or 0) + 1
    if state.addonIntent and state.addonIntent.order == state.order then
        state.addonIntent = U().copyShallow(state.addonIntent)
        state.addonIntent.serial = state.commandSerial
    else
        state.addonIntent = nil
    end
    state.lastCommandAt = U().nowMs()
    if groupStaging then return end
    temporaryStaySuperseded(actor, state)
    writeStable(actor, entry, state)
    if SC.Autonomy and type(SC.Autonomy.episodeStatus) == "function"
        and type(SC.Autonomy.interrupt) == "function" then
        local episode = SC.Autonomy.episodeStatus(actor)
        if episode and episode.paused then SC.Autonomy.interrupt(actor, "new_command") end
    end
    stopActivity(actor)
end

local function resolve(id)
    if type(id) ~= "string" or id == "" then return nil, nil, "invalid_id" end
    local actor, entry = U().resolveActor(id)
    if not actor then return nil, nil, "unknown_companion" end
    if U().isDead(actor) then return nil, entry, "dead" end
    return actor, entry, nil
end

local function clearWorkState(state)
    state.addonIntent = nil
    if state.workMode == "build" then state.workMode = state.returnWorkMode or "auto" end
    state.workTarget = nil
    state.returnOrder = nil
    state.returnWorkMode = nil
end

local function restoreResidentForOrder(label, id, snapshot, originalCause)
    local called, restored, reason = SC.Call.checked("commands", label, function()
        local restore = SC.BaseLife and SC.BaseLife.restoreResident
        local failure = "resident_restore_unavailable"
        if type(restore) == "function" then
            local ok, result, detail = SC.Call.protected(restore, id, snapshot)
            if ok and result == true then return true end
            failure = (ok and detail or (not ok and result)) or "resident_restore_failed"
        end
        if originalCause then failure = tostring(originalCause) .. ": " .. tostring(failure) end
        return false, failure
    end)
    if called and restored == true then return true end
    return false, called and reason or restored
end

local function incompleteDutyRollback(reason)
    return type(reason) == "string" and reason:find("base_duty_rollback_incomplete:", 1, true) == 1
end

local function setOrder(actor, entry, state, order, anchor, updates, retainSerial)
    local id = U().idOf(actor)
    local retainedCargo = false
    if not groupStaging and state.order == "base_duty" and order ~= "base_duty" then
        if SC.BaseWatch and type(SC.BaseWatch.isLeaderId) == "function"
            and SC.BaseWatch.isLeaderId(id) then
            return false, "base_watch_leader_on_duty"
        end
        if not SC.BaseLife or type(SC.BaseLife.setDuty) ~= "function"
            or type(SC.BaseLife.snapshotResident) ~= "function"
            or type(SC.BaseLife.restoreResident) ~= "function" then
            return false, "base_duty_release_unavailable"
        end
        local residentSnapshot, snapshotReason = SC.BaseLife.snapshotResident(id)
        if not residentSnapshot then return false, snapshotReason end
        local resident = type(SC.BaseLife.resident) == "function"
            and SC.BaseLife.resident(id) or nil
        local function releaseDuty()
            if not resident then return true end
            local called, changed, reason, cargoReason = pcall(SC.BaseLife.setDuty, id, false)
            if not called or changed ~= true then
                return false, called and reason or changed
            end
            retainedCargo = retainedCargo or cargoReason == "base_cargo_retained"
            return true
        end
        local function cancelBaseWork()
            if not SC.BaseWork or type(SC.BaseWork.cancel) ~= "function" then
                return true
            end
            local called, cancelled, reason = pcall(SC.BaseWork.cancel,
                actor, "left_base_duty")
            if not called or cancelled ~= true then
                return false, called and reason or cancelled
            end
            retainedCargo = retainedCargo or reason == "base_cargo_retained"
            return true
        end
        local function failedRelease(cause)
            if not restoreResidentForOrder("base-duty-rollback-resident", id, residentSnapshot, cause) then
                cause = "base_duty_rollback_incomplete:" .. tostring(cause)
            end
            return false, cause, "base_duty_release"
        end
        if resident and resident.role == "chef" then
            -- BaseLife cancels the Chef receipt through its job owner. Generic
            -- BaseWork cancellation cannot do that while a native recipe has
            -- committed, so it follows the accepted duty release.
            local released, reason = releaseDuty()
            if not released then return false, reason or "base_duty_change_failed", "base_duty_release" end
            local cancelled, cancelReason = cancelBaseWork()
            if not cancelled then
                return failedRelease(cancelReason or "base_work_cancel_failed")
            end
        else
            -- Fail closed while a sorter still owns stock. Releasing resident
            -- duty first would otherwise leave base_duty under duty=false.
            local cancelled, cancelReason = cancelBaseWork()
            if not cancelled then return false, cancelReason or "base_work_cancel_failed", "base_duty_release" end
            local released, reason = releaseDuty()
            if not released then
                return failedRelease(reason or "base_duty_change_failed")
            end
        end
    end
    clearWorkState(state)
    state.order = order
    state.guardSide = nil
    state.tacticalTarget = nil
    state.pendingInteraction = nil
    if anchor then state.anchor = positionTable(anchor) end
    if order == "follow" or order == "regroup" then state.anchor = nil end
    -- Follow variants share the same release transaction. Apply their options
    -- only after it succeeds, in time for the one command snapshot below.
    for key, value in pairs(updates or {}) do state[key] = value end
    if retainSerial then
        temporaryStaySuperseded(actor, state)
        writeStable(actor, entry, state)
    else
        markCommand(actor, entry, state)
    end
    return true, retainedCargo and "base_order_cargo_retained" or order
end

-- Put a companion on base duty. `role` overrides its current base role, and
-- `post` is the square a guard keeps watch over (the base core otherwise).
local function enterBaseDuty(actor, entry, state, role, post)
    if not SC.BaseLife or type(SC.BaseLife.active) ~= "function"
        or SC.BaseLife.active() == nil then return false, "base_missing" end
    local id = U().idOf(actor)
    local assignment, reason
    if type(SC.BaseLife.planResidentAssignment) == "function" then
        assignment, reason = SC.BaseLife.planResidentAssignment(id, role, true)
    else
        local resident = type(SC.BaseLife.resident) == "function" and SC.BaseLife.resident(id) or nil
        assignment = { actorId = id, role = role or (resident and resident.role) or "generalist",
            duty = true }
    end
    if assignment == nil then return false, reason end
    if groupStaging then
        if not groupCurrentPlan then return false, "group_base_plan_missing" end
        groupCurrentPlan.baseAssignment = assignment
    else
        local assigned
        if type(SC.BaseLife.applyResidentAssignment) == "function" then
            assigned, reason = SC.BaseLife.applyResidentAssignment(assignment)
        elseif role == nil and type(SC.BaseLife.setDuty) == "function" then
            assigned, reason = SC.BaseLife.setDuty(id, true)
        else
            assigned, reason = SC.BaseLife.assign(id, assignment.role, true)
        end
        if assigned ~= true then return false, reason end
    end
    clearWorkState(state)
    state.order = "base_duty"
    state.anchor = post and positionTable(post) or U().copyShallow(SC.BaseLife.active().core)
    state.tacticalTarget, state.pendingInteraction = nil, nil
    markCommand(actor, entry, state)
    return true, "base_duty"
end

local function handleBaseDuty(actor, entry, state)
    return enterBaseDuty(actor, entry, state)
end

-- Stay and guard given inside the active base mean "live here": the companion
-- goes on base duty instead of standing on one square.
local function insideActiveBase(point)
    return point ~= nil and SC.BaseLife ~= nil
        and type(SC.BaseLife.active) == "function" and SC.BaseLife.active() ~= nil
        and type(SC.BaseLife.isInside) == "function" and SC.BaseLife.isInside(point) == true
end

local function handleSetBaseRole(actor, entry, state, payload)
    if not SC.BaseLife or type(SC.BaseLife.assign) ~= "function" then
        return false, "base_life_unavailable"
    end
    local role = type(payload) == "table" and payload.role or payload
    if type(role) ~= "string" or not SC.BaseLife.ROLES[role] then
        return false, "invalid_base_role"
    end
    -- Selecting a job is the whole assignment. It places the companion on
    -- base duty so the role can find work without a second command.
    local assigned, reason = enterBaseDuty(actor, entry, state, role)
    if assigned ~= true then return false, reason end
    return true, "base_role_" .. role
end

local function handleCookMeal(actor, entry, state, payload, player)
    if not SC.ChefWork or type(SC.ChefWork.requestMeal) ~= "function" then
        return false, "chef_work_unavailable"
    end
    local queued, result = SC.ChefWork.requestMeal(actor, player)
    return queued == true, queued and "chef_meal_requested" or result
end

local function handleWorkMode(actor, entry, state, payload)
    local mode = type(payload) == "table" and payload.mode or payload
    if not workModes[mode] then return false, "invalid_work_mode" end
    if state.order == "work" then
        state.order = "stay"
        state.anchor = positionTable(actor)
        state.workTarget = nil
        state.returnOrder = nil
        state.returnWorkMode = nil
    end
    state.workMode = mode
    markCommand(actor, entry, state)
    return true, "work_mode_" .. mode
end

local function barricadeTarget(actor, payload)
    local object = type(payload) == "table" and payload.object or payload
    if object == nil or not U().hasMethod(object, "getBarricadeForCharacter") then
        return nil, nil, "invalid_barricade_target"
    end
    local square = U().loadedSquare(object)
    local index, indexOk = U().call(object, "getObjectIndex")
    if not square or not indexOk or tonumber(index) == nil or tonumber(index) < 0 then
        return nil, nil, "unloaded_barricade_target"
    end
    local allowed, allowedOk = U().call(object, "isBarricadeAllowed")
    local canBarricade, canOk = U().call(object, "getCanBarricade")
    if (not allowedOk or allowed ~= true) and (not canOk or canBarricade ~= true) then
        return nil, nil, "barricade_not_allowed"
    end
    local open, openOk = U().call(object, "IsOpen")
    -- A saved camp blueprint can outlive someone opening its door. Let the
    -- assigned worker reach and close that door before starting the planks.
    if openOk and open == true
        and not (type(payload) == "table" and payload.baseJobId ~= nil) then
        return nil, nil, "close_target_first"
    end
    local side = type(payload) == "table" and payload.barricadeSide or nil
    local selectedMethod = side == "same" and "getBarricadeOnSameSquare"
        or side == "opposite" and "getBarricadeOnOppositeSquare"
        or "getBarricadeForCharacter"
    local existing, existingOk
    if selectedMethod == "getBarricadeForCharacter" then
        existing, existingOk = U().call(object, selectedMethod, actor)
    else
        existing, existingOk = U().call(object, selectedMethod)
    end
    if existingOk and existing then
        local canAdd, canAddOk = U().call(existing, "canAddPlank")
        if canAddOk and canAdd ~= true then return nil, nil, "barricade_full" end
    end
    return object, square, nil
end

local function describeWorkObject(object)
    if not SC.BaseLife or type(SC.BaseLife.describeObject) ~= "function" then
        return nil, "work_object_identity_unavailable"
    end
    local descriptor, reason = SC.BaseLife.describeObject(object, true)
    if type(descriptor) ~= "table" or type(descriptor.objectId) ~= "string" then
        return nil, reason or "work_object_identity_unavailable"
    end
    return descriptor
end

local function handleBarricade(actor, entry, state, payload)
    local object, square, reason = barricadeTarget(actor, payload)
    if not object then return false, reason end
    local descriptor, identityReason = describeWorkObject(object)
    if not descriptor then return false, identityReason end
    local side = type(payload) == "table" and payload.barricadeSide or nil
    local selectedMethod = side == "same" and "getBarricadeOnSameSquare"
        or side == "opposite" and "getBarricadeOnOppositeSquare"
        or "getBarricadeForCharacter"
    local existing
    if selectedMethod == "getBarricadeForCharacter" then
        existing = select(1, U().call(object, selectedMethod, actor))
    else
        existing = select(1, U().call(object, selectedMethod))
    end
    local initialPlanks = 0
    if existing then
        local count, countOk = U().call(existing, "getNumPlanks")
        if countOk and tonumber(count) then initialPlanks = math.max(0, math.floor(tonumber(count))) end
    end
    local previousOrder = state.order == "work" and state.returnOrder or state.order
    if previousOrder ~= "follow" and previousOrder ~= "stay" and previousOrder ~= "guard"
        and previousOrder ~= "base_duty" then
        previousOrder = "stay"
    end
    state.returnOrder = previousOrder
    state.returnWorkMode = state.workMode == "build"
        and (workModes[state.returnWorkMode] and state.returnWorkMode or "auto")
        or (workModes[state.workMode] and state.workMode or "auto")
    state.order = "work"
    state.workMode = "build"
    state.tacticalTarget = nil
    state.pendingInteraction = nil
    state.workTarget = {
        object = object,
        x = descriptor.x,
        y = descriptor.y,
        z = descriptor.z,
        objectIndex = descriptor.objectIndex,
        objectId = descriptor.objectId,
        objectSignature = descriptor.objectSignature,
        initialPlanks = initialPlanks,
        baseJobId = type(payload) == "table" and payload.baseJobId or nil,
        barricadeSide = side == "same" and "same"
            or side == "opposite" and "opposite" or nil,
        kind = "barricade",
    }
    markCommand(actor, entry, state)
    return true, "barricade_ordered"
end

local function targetedWorkObject(actor, payload, kind)
    local object = type(payload) == "table" and payload.object or payload
    if object == nil then return nil, nil, "invalid_" .. tostring(kind) .. "_target" end
    local square = U().loadedSquare(object)
    local index, indexOk = U().call(object, "getObjectIndex")
    if not square or not indexOk or tonumber(index) == nil or tonumber(index) < 0 then
        return nil, nil, "unloaded_" .. tostring(kind) .. "_target"
    end
    if kind == "remove_barricade" then
        if not U().hasMethod(object, "getBarricadeForCharacter") then
            return nil, nil, "invalid_remove_barricade_target"
        end
        local barricaded, barricadedOk = U().call(object, "isBarricaded")
        if not barricadedOk or barricaded ~= true then
            return nil, nil, "target_is_not_barricaded"
        end
    elseif kind == "force_open" then
        if not SC.ForceEntry then return nil, nil, "force_open_unavailable" end
        local allowed, why = SC.ForceEntry.eligible(object, actor)
        if allowed ~= true then return nil, nil, why end
    elseif kind == "dismantle" then
        local isThumpable = false
        if type(instanceof) == "function" then
            local ok, value = pcall(instanceof, object, "IsoThumpable")
            isThumpable = ok and value == true
        end
        local dismantlable, dismantlableOk = U().call(object, "isDismantable")
        if not isThumpable or not dismantlableOk or dismantlable ~= true then
            return nil, nil, "target_is_not_dismantlable"
        end
    else
        return nil, nil, "unsupported_targeted_work"
    end
    return object, square, nil
end

local function handleTargetedWork(actor, entry, state, payload, kind)
    local object, square, reason = targetedWorkObject(actor, payload, kind)
    if not object then return false, reason end
    local descriptor, identityReason = describeWorkObject(object)
    if not descriptor then return false, identityReason end
    local previousOrder = state.order == "work" and state.returnOrder or state.order
    if previousOrder ~= "follow" and previousOrder ~= "stay" and previousOrder ~= "guard"
        and previousOrder ~= "base_duty" then
        previousOrder = "stay"
    end
    state.returnOrder = previousOrder
    state.returnWorkMode = state.workMode == "build"
        and (workModes[state.returnWorkMode] and state.returnWorkMode or "auto")
        or (workModes[state.workMode] and state.workMode or "auto")
    state.order = "work"
    state.workMode = "build"
    state.tacticalTarget = nil
    state.pendingInteraction = nil
    state.workTarget = {
        object = object,
        x = descriptor.x,
        y = descriptor.y,
        z = descriptor.z,
        objectIndex = descriptor.objectIndex,
        objectId = descriptor.objectId,
        objectSignature = descriptor.objectSignature,
        kind = kind,
        barricadeSide = kind == "remove_barricade" and type(payload) == "table"
            and payload.barricadeSide or nil,
    }
    markCommand(actor, entry, state)
    return true, kind .. "_ordered"
end

local function handleFinishWork(actor, entry, state, payload)
    if state.order ~= "work" or state.workMode ~= "build"
        or type(state.workTarget) ~= "table"
        or targetedWorkKinds[state.workTarget.kind] ~= true then
        return false, "no_verified_targeted_work"
    end
    local completedTarget = state.workTarget
    local completedKind = completedTarget.kind
    if SC.Objectives and type(SC.Objectives.noteEvent) == "function" then
        SC.Objectives.noteEvent(state, "worked", { activity = completedKind })
    end
    local baseJobId = state.workTarget.baseJobId
    local nextOrder = state.returnOrder
    if nextOrder ~= "follow" and nextOrder ~= "stay" and nextOrder ~= "guard"
        and nextOrder ~= "base_duty" then
        nextOrder = "stay"
    end
    state.order = nextOrder
    state.workMode = workModes[state.returnWorkMode] and state.returnWorkMode or "auto"
    state.workTarget = nil
    state.returnOrder = nil
    state.returnWorkMode = nil
    state.tacticalTarget = nil
    state.pendingInteraction = nil
    if nextOrder == "stay" and not state.anchor then state.anchor = positionTable(actor) end
    if nextOrder == "follow" then state.anchor = nil end
    if baseJobId and SC.BaseLife then
        local reason = type(payload) == "table" and payload.reason or nil
        local object = SC.BaseLife.resolveObject(completedTarget)
        local side = completedTarget.barricadeSide
        local method = side == "same" and "getBarricadeOnSameSquare"
            or side == "opposite" and "getBarricadeOnOppositeSquare"
            or "getBarricadeForCharacter"
        local barricade
        if object then
            if method == "getBarricadeForCharacter" then
                barricade = select(1, U().call(object, method, actor))
            else
                barricade = select(1, U().call(object, method))
            end
        end
        local canAdd = barricade and select(1, U().call(barricade, "canAddPlank"))
        if reason == "barricade_completed" and barricade and canAdd == false then
            SC.BaseLife.completeJob(baseJobId, U().idOf(actor), "barricaded")
        else
            SC.BaseLife.blockJob(baseJobId, U().idOf(actor),
                reason or "barricade_unverified")
        end
    end
    if (completedKind == "remove_barricade" or completedKind == "dismantle")
        and SC.Factions and type(SC.Factions.atPosition) == "function"
        and type(SC.Factions.noteOffense) == "function" then
        local faction = SC.Factions.atPosition(completedTarget)
        if faction then SC.Factions.noteOffense(faction.id, "barricade", 1) end
    end
    markCommand(actor, entry, state)
    return true, "work_finished"
end

local function handleFollow(actor, entry, state, payload, player)
    return setOrder(actor, entry, state, "follow")
end

local function handleAssignFollowCar(actor, entry, state, payload, player)
    if not SC.Convoy then return false, "convoy_unavailable" end
    local vehicle = type(payload) == "table" and payload.vehicle or nil
    local sqlId, reason = SC.Convoy.preflight(actor, vehicle, player)
    if not sqlId then return false, reason end
    local accepted, orderReason, releaseContext = setOrder(actor, entry, state, "follow", nil, {
        rideWithPlayer = true, followCarSqlId = sqlId,
    })
    if accepted ~= true then return false, orderReason, releaseContext end
    if groupStaging then return true, "follow_car_assigned" end
    SC.Convoy.activate(actor)
    if SC.Vehicle and SC.Vehicle.invalidateManifests then
        SC.Vehicle.invalidateManifests()
    end
    return true, "follow_car_assigned"
end

local function handleCancelFollowCar(actor, entry, state)
    if state.followCarSqlId == nil then return false, "no_follow_car" end
    state.followCarSqlId = nil
    markCommand(actor, entry, state)
    if SC.Convoy then SC.Convoy.release(actor, "player_cancelled") end
    if SC.Vehicle and SC.Vehicle.invalidateManifests then
        SC.Vehicle.invalidateManifests()
    end
    return true, "follow_car_cancelled"
end

local function handleCautiousFollow(actor, entry, state)
    local accepted, reason, releaseContext = setOrder(actor, entry, state, "follow", nil, {
        moveMode = "sneak", moveModeVersion = 2, scavenge = true,
    })
    if accepted ~= true then return false, reason, releaseContext end
    return true, "cautious_follow"
end

local function handleStay(actor, entry, state)
    if insideActiveBase(actor) then
        local onDuty, dutyReason = enterBaseDuty(actor, entry, state)
        if onDuty then return onDuty, dutyReason end
    end
    return setOrder(actor, entry, state, "stay", actor)
end

-- Guard inside the base joins the base as a guard who watches the chosen
-- square; outside it, guard keeps its post as before.
local function handleGuard(actor, entry, state, payload)
    local anchor = type(payload) == "table" and (payload.square or payload.target) or nil
    if anchor ~= nil then
        anchor = U().loadedSquare(anchor)
        if anchor == nil then return false, "invalid_guard_post" end
    end
    local post = SC.GuardPost.detect(actor, anchor or actor)
    if post then
        return setOrder(actor, entry, state, "guard", post, {
            guardSide = { x = post.dx, y = post.dy },
        })
    end
    if insideActiveBase(anchor or actor) then
        local onDuty, dutyReason = enterBaseDuty(actor, entry, state, "guard", anchor or actor)
        if onDuty then return onDuty, dutyReason end
    end
    return setOrder(actor, entry, state, "guard", anchor or actor)
end

local function handleRegroup(actor, entry, state)
    return setOrder(actor, entry, state, "regroup")
end

local function handleRetreat(actor, entry, state)
    return setOrder(actor, entry, state, "retreat")
end

local function handleFollowDistance(actor, entry, state, payload)
    local value = type(payload) == "table" and payload.distance or payload
    value = tonumber(value)
    if not followDistances[value] then return false, "invalid_follow_distance" end
    state.followDistance = value
    markCommand(actor, entry, state)
    return true, "follow_distance"
end

local function handleScavenge(actor, entry, state, payload)
    local value = payload
    if type(payload) == "table" then value = payload.enabled end
    if type(value) ~= "boolean" then return false, "invalid_boolean" end
    state.scavenge = value
    markCommand(actor, entry, state)
    return true, value and "scavenge_on" or "scavenge_off"
end

local function handleAllowOverload(actor, entry, state, payload)
    local value = payload
    if type(payload) == "table" then value = payload.enabled end
    if type(value) ~= "boolean" then return false, "invalid_boolean" end
    state.allowOverload = value
    if SC.Logistics and type(SC.Logistics.reset) == "function" then
        SC.Logistics.reset(actor)
    end
    markCommand(actor, entry, state)
    return true, value and "overload_allowed" or "overload_disallowed"
end

local function handleRideWithPlayer(actor, entry, state, payload)
    local value = payload
    if type(payload) == "table" then value = payload.enabled end
    if type(value) ~= "boolean" then return false, "invalid_boolean" end
    state.rideWithPlayer = value
    if not groupStaging and SC.Vehicle and type(SC.Vehicle.invalidateManifests) == "function" then
        SC.Vehicle.invalidateManifests()
    end
    markCommand(actor, entry, state)
    return true, value and "ride_with_player_on" or "ride_with_player_off"
end

local function handleMoveMode(actor, entry, state, payload)
    local value = type(payload) == "table" and payload.mode or payload
    if not moveModes[value] then return false, "invalid_move_mode" end
    state.moveMode = value
    state.moveModeVersion = 2
    markCommand(actor, entry, state)
    return true, value
end

local function handleCombatDoctrine(actor, entry, state, payload)
    local value = type(payload) == "table"
        and (payload.doctrine or payload.mode) or payload
    if not applyDoctrine(state, value) then return false, "invalid_combat_doctrine" end
    markCommand(actor, entry, state)
    if groupStaging then return true, value end
    if SC.Combat and type(SC.Combat.equipPreferred) == "function" then
        -- Doctrine changes engagement behaviour only. Re-equip from the saved
        -- loadout preference so Ranged Support/Stealth cannot silently override
        -- an explicit melee, quiet, firearm, or best-available choice.
        pcall(SC.Combat.equipPreferred, actor, state.weaponPriority)
    end
    return true, value
end

local function handleWeaponPriority(actor, entry, state, payload)
    local value = type(payload) == "table" and payload.priority or payload
    if not weaponPriorities[value] then return false, "invalid_weapon_priority" end
    state.weaponPriority = value
    markCommand(actor, entry, state)
    if groupStaging then return true, value end
    if SC.Combat and type(SC.Combat.clearManualWeapon) == "function" then
        SC.Combat.clearManualWeapon(actor)
    end
    if SC.Combat and type(SC.Combat.equipPreferred) == "function" then
        local ok, equipped, equipReason, equipDetails = pcall(
            SC.Combat.equipPreferred, actor, value)
        if ok and equipped == true then
            return true, equipReason or "weapon_equipped", equipDetails
        end
        return true, equipped == false and "weapon_priority_equip_deferred"
            or "weapon_priority_saved", {
                equipReason = ok and equipReason or equipped,
                weaponName = type(equipDetails) == "table" and equipDetails.weaponName or nil,
            }
    end
    return true, "weapon_priority_saved"
end

local function handleHoldFire(actor, entry, state)
    state.holdFire = true
    markCommand(actor, entry, state)
    return true, "hold_fire"
end

local function handleFireAtWill(actor, entry, state)
    state.holdFire = false
    markCommand(actor, entry, state)
    return true, "fire_at_will"
end

local function handleTargetDesignation(actor, entry, state, payload, mode)
    local target = type(payload) == "table" and (payload.target or payload.actor) or payload
    if not U().isZombie(target) or U().isGoneTarget(target) then
        return false, "invalid_target"
    end
    if not U().sameFloor(actor, target) then return false, "target_other_floor" end
    if mode == "focus" and state.holdFire == true then
        return false, "hold_fire_active"
    end
    local maximum = math.max(1, U().config("viewPeekMaximumDistance"))
    if U().distanceSq(actor, target) > maximum * maximum then
        return false, "target_too_far"
    end
    local issuedAt = U().nowMs()
    local previous = state.targetDesignation
    local pushWindow = math.max(500,
        U().config("combatPushWindowMs"))
    local pushed = mode == "focus" and type(previous) == "table"
        and previous.mode == "focus" and previous.actor == target
        and issuedAt - (tonumber(previous.issuedAt) or -math.huge) <= pushWindow
    local alreadyPushed = pushed and previous.pushed == true
    if pushed and not alreadyPushed and SC.Relationship
        and type(SC.Relationship.noteEvent) == "function" then
        SC.Relationship.noteEvent(state, "combat_push", {
            morale = -(U().config("combatPushMoraleCost")),
            stress = U().config("combatPushStressCost"),
            counter = "combatPushes",
        })
    end
    state.targetDesignation = {
        actor = target,
        mode = mode,
        issuedAt = issuedAt,
        -- Re-clicking an already active push renews its lifetime but remains the
        -- same episode: no second cost, refusal, or outcome credit.
        serial = alreadyPushed and previous.serial
            or (tonumber(state.commandSerial) or 0) + 1,
        pushed = pushed == true,
        pushIssuedAt = pushed and (tonumber(previous.pushIssuedAt) or issuedAt) or nil,
        untilAt = issuedAt
            + math.max(1000, U().config("combatDesignationDurationMs")),
    }
    markCommand(actor, entry, state)
    if alreadyPushed then return true, "target_push_active" end
    if pushed then return true, "target_pushed" end
    return true, mode == "focus" and "target_designated" or "target_avoided"
end

local function handleDesignateTarget(actor, entry, state, payload)
    return handleTargetDesignation(actor, entry, state, payload, "focus")
end

local function handleAvoidTarget(actor, entry, state, payload)
    return handleTargetDesignation(actor, entry, state, payload, "avoid")
end

local function handleAssignObjective(actor, entry, state, payload)
    local kind = type(payload) == "table" and payload.kind or payload
    if not SC.Objectives or type(SC.Objectives.assign) ~= "function" then
        return false, "objectives_unavailable"
    end
    local assigned, reason = SC.Objectives.assign(actor, state, kind)
    if not assigned then return false, reason end
    markCommand(actor, entry, state)
    return true, reason or "objective_assigned"
end

local function handleHoldFirePolicy(actor, entry, state, payload)
    local value = payload
    if type(payload) == "table" then value = payload.enabled end
    if type(value) ~= "boolean" then return false, "invalid_boolean" end
    state.holdFire = value
    markCommand(actor, entry, state)
    return true, value and "hold_fire" or "fire_at_will"
end

local function commandTarget(payload)
    if type(payload) ~= "table" then return payload end
    return payload.square or payload.target or payload.object or payload
end

local function resolvedMoveMode(state, player)
    if SC.Positioning and type(SC.Positioning.resolveMoveMode) == "function" then
        return SC.Positioning.resolveMoveMode(state.moveMode, player)
    end
    return state.moveMode == "copy" and "walk" or state.moveMode
end

-- Moves, room checks and doors ask Navigation at once, which refuses while an
-- activity holds the companion. So they end it first, as Follow does once it is
-- accepted. Anything above routine work (treatment, driving, survival, another
-- player action) keeps its owner, and the order is refused. A resident who
-- cannot stop this instant gets the order as soon as they can.
local function freeForOrder(actor, state, action)
    local service = SC.ActionSupervisor
    if type(service) ~= "table" or type(service.movementPermission) ~= "function" then return true end
    local free, reason = service.movementPermission(actor, action, { action = action })
    if free == true then return true end
    local held, routine = service.current(actor), service.Priority.WORK
    if not held or held.priority > routine then return false, reason end
    local later = state.order == "base_duty" and "base_duty_release" or nil
    if later and SC.BaseWork and type(SC.BaseWork.cancel) == "function" then
        local called, stopped, why = SC.Call.checked("commands", "command-camp-work",
            SC.BaseWork.cancel, actor, "new_command")
        if not called or stopped ~= true then return false, called and why or stopped, later end
    end
    stopActivity(actor)
    if service.current(actor) == held then service.cancel(actor, "new_command", routine + 1) end
    free, reason = service.movementPermission(actor, action, { action = action })
    if free == true then return true end
    return false, reason, later
end

local function handleMoveTo(actor, entry, state, payload, player)
    local target = commandTarget(payload)
    local square = U().loadedSquare(target)
    if not square or not U().isSquareFree(square) then return false, "invalid_destination" end
    if not SC.Navigation or type(SC.Navigation.request) ~= "function" then return false, "navigation_unavailable" end
    local free, held, later = freeForOrder(actor, state, "ordered_move")
    if not free then return false, held, later end
    local accepted, status = SC.Navigation.request(actor, square,
        resolvedMoveMode(state, player), {
        action = "ordered_move",
        targetSquare = square,
        ladderOrder = true,
    })
    if not accepted then return false, status or "movement_rejected" end
    clearWorkState(state)
    state.order = "move_to"
    state.tacticalTarget = positionTable(square)
    markCommand(actor, entry, state)
    return true, status or "moving"
end

local function handleDoor(actor, entry, state, payload, player, action)
    local object = type(payload) == "table" and (payload.object or payload.door) or payload
    if not object then return false, "missing_door" end
    if not SC.Navigation then return false, "navigation_unavailable" end
    if U().distance(actor, object) > 1.75 then
        local previousOrder = state.order == "interact" and state.returnOrder or state.order
        if previousOrder ~= "follow" and previousOrder ~= "stay"
            and previousOrder ~= "guard" and previousOrder ~= "base_duty" then
            previousOrder = "stay"
        end
        local square = U().squareOf(object)
        if not square then return false, "invalid_door" end
        if type(SC.Navigation.request) ~= "function" then return false, "navigation_unavailable" end
        local free, held, later = freeForOrder(actor, state, "approach_interaction")
        if not free then return false, held, later end
        local accepted, status = SC.Navigation.request(actor, square,
            resolvedMoveMode(state, player), {
            action = "approach_interaction",
            pendingAction = action,
            object = object,
            targetSquare = square,
        })
        if not accepted then return false, status or "approach_rejected" end
        clearWorkState(state)
        state.returnOrder = previousOrder
        state.pendingInteraction = {
            object = object,
            action = action,
            startedAt = U().nowMs(),
            returnOrder = previousOrder,
        }
        state.order = "interact"
        markCommand(actor, entry, state)
        return true, status or "approaching_interaction"
    end
    if type(SC.Navigation.interact) ~= "function" then return false, "navigation_unavailable" end
    local free, held, later = freeForOrder(actor, state, action)
    if not free then return false, held, later end
    local accepted, status = SC.Navigation.interact(actor, object, action)
    if not accepted then return false, status or "interaction_rejected" end
    markCommand(actor, entry, state)
    return true, status or action
end

local function handleFinishInteraction(actor, entry, state)
    if state.order ~= "interact" or type(state.pendingInteraction) ~= "table" then
        return false, "no_pending_interaction"
    end
    local returnOrder = state.returnOrder or state.pendingInteraction.returnOrder
    if returnOrder ~= "follow" and returnOrder ~= "stay"
        and returnOrder ~= "guard" and returnOrder ~= "base_duty" then
        returnOrder = "stay"
    end
    state.pendingInteraction = nil
    state.tacticalTarget = nil
    state.returnOrder, state.returnWorkMode = nil, nil
    state.order = returnOrder
    if returnOrder == "follow" then
        state.anchor = nil
    elseif type(state.anchor) ~= "table" then
        state.anchor = positionTable(actor)
    end
    markCommand(actor, entry, state)
    return true, "interaction_complete_" .. returnOrder
end

local function handleCheckRoom(actor, entry, state, payload)
    local target = commandTarget(payload)
    local square = U().loadedSquare(target)
    if not square then return false, "invalid_room_target" end
    local room, roomChecked = U().call(square, "getRoom")
    if not roomChecked or room == nil then return false, "room_check_requires_room" end
    local _, _, actorZ = U().position(actor)
    local _, _, targetZ = U().position(square)
    if math.floor(actorZ or 0) ~= math.floor(targetZ or 0) then return false, "room_check_wrong_floor" end
    if not SC.Navigation or type(SC.Navigation.request) ~= "function" then return false, "navigation_unavailable" end
    local free, held, later = freeForOrder(actor, state, "check_room")
    if not free then return false, held, later end
    local accepted, status = SC.Navigation.request(actor, square, "sneak", {
        action = "check_room",
        orderedFloor = math.floor(targetZ or 0),
        targetSquare = square,
    })
    if not accepted then return false, status or "room_check_rejected" end
    local previousOrder = state.order
    if previousOrder ~= "follow" and previousOrder ~= "stay"
        and previousOrder ~= "guard" and previousOrder ~= "base_duty" then
        previousOrder = "stay"
    end
    clearWorkState(state)
    state.returnOrder = previousOrder
    state.order = "check_room"
    state.tacticalTarget = positionTable(square)
    markCommand(actor, entry, state)
    return true, status or "checking_room"
end

local function handleFinishRoomCheck(actor, entry, state)
    local returnOrder = state.returnOrder
    if returnOrder ~= "follow" and returnOrder ~= "stay"
        and returnOrder ~= "guard" and returnOrder ~= "base_duty" then
        returnOrder = "stay"
    end
    state.returnOrder, state.returnWorkMode = nil, nil
    state.tacticalTarget, state.pendingInteraction = nil, nil
    state.order = returnOrder
    if returnOrder == "follow" then
        state.anchor = nil
    elseif type(state.anchor) ~= "table" then
        state.anchor = positionTable(actor)
    end
    markCommand(actor, entry, state)
    return true, "room_check_complete_" .. returnOrder
end

local function vehicleAction(actor, entry, state, payload, player, action)
    local vehicle
    if type(payload) == "table" then vehicle = payload.vehicle else vehicle = payload end
    if action == "board_vehicle" and not vehicle and player then
        vehicle = select(1, U().call(player, "getVehicle"))
    elseif action == "exit_vehicle" and not vehicle then
        vehicle = select(1, U().call(actor, "getVehicle"))
    end
    if not vehicle then return false, "vehicle_unavailable" end
    if action == "exit_vehicle" and SC.Vehicle
        and type(SC.Vehicle.isStationary) == "function" then
        local stopped, stopReason = SC.Vehicle.isStationary(vehicle)
        if stopped ~= true then return false, stopReason or "vehicle_moving" end
    end
    local accepted, reason = U().move(actor, "walk", {
        action = action,
        vehicle = vehicle,
        seat = type(payload) == "table" and payload.seat or nil,
        transactional = true,
        immediateCommand = true,
        playerCommand = true,
    })
    if not accepted and not (action == "exit_vehicle" and SC.Vehicle
        and SC.Vehicle.EXIT_ANIMATING and reason == SC.Vehicle.EXIT_ANIMATING) then
        return false, action .. "_rejected"
    end
    markCommand(actor, entry, state)
    return true, action
end

local function callUI(methodName, ...)
    local ui = SC.UI
    if type(ui) ~= "table" then return false end
    local method = ui[methodName]
    if type(method) ~= "function" then return false end
    local ok, result = pcall(method, ...)
    if not ok then ok, result = pcall(method, ui, ...) end
    return ok and (result == true or methodName == "showStatus" and type(result) == "table")
end

local function handleOpenInventory(actor, entry, state, payload, player)
    if callUI("openInventory", actor, player) then return true, "inventory_opened" end
    return false, "ui_unavailable"
end

local function handleOpenHealth(actor, entry, state, payload, player)
    if callUI("openHealth", actor, player) then return true, "health_opened" end
    return false, "ui_unavailable"
end

local function handleEmote(actor, entry, state, payload)
    local emote = type(payload) == "table" and payload.emote or payload
    if not SC.Relationship or type(SC.Relationship.playEmote) ~= "function" then
        return false, "emote_unavailable"
    end
    return SC.Relationship.playEmote(actor, emote)
end

local function handleRecruit(actor, entry, state, payload, player)
    if state.factionId ~= nil or type(entry) == "table" and entry.factionId ~= nil then
        return false, "faction_members_cannot_be_recruited"
    end
    if state.recruited then return true, "already_recruited" end
    if SC.PeopleStrangers and not SC.PeopleStrangers.canRecruit(entry) then
        return false, "help_unavailable"
    end
    if state.formerBandit and SC.BanditCaptivity then
        local ready, reason = SC.BanditCaptivity.canRecruit(state.formerBandit)
        if not ready then return false, reason end
        state.formerBandit = { takenHour = state.formerBandit.takenHour, joined = true }
    end
    state.householdRefugee, state.refugeeLeaveHour = nil, nil
    state.recruited = true
    state.order = "follow"
    state.rideWithPlayer = true
    state.scavenge = recruitScavengeDefault()
    state.moveMode = "copy"
    state.moveModeVersion = 2
    applyDoctrine(state, teamDoctrineForPlayer(player))
    state.trust = math.max(state.trust or 0, 1)
    if SC.Relationship and type(SC.Relationship.noteEvent) == "function" then
        SC.Relationship.noteEvent(state, "recruited", {
            trust = 4, bond = 2, morale = 3, counter = "recruited",
        })
    end
    markCommand(actor, entry, state)
    if SC.Vehicle and type(SC.Vehicle.invalidateManifests) == "function" then
        SC.Vehicle.invalidateManifests()
    end
    local nicknameSpoken = false
    if SC.NicknameLife and type(SC.NicknameLife.onRecruit) == "function" then
        local ok, spoken = pcall(SC.NicknameLife.onRecruit, actor, player)
        nicknameSpoken = ok and spoken == true
    end
    if not nicknameSpoken and SC.Dialogue and type(SC.Dialogue.say) == "function" then
        SC.Dialogue.say(actor, "team.recruit", nil, nil,
            { state = state, fallback = U().text("IGUI_SC_Recruit_Response", "All right. I will come with you.") })
    elseif not nicknameSpoken then
        U().say(actor, U().text("IGUI_SC_Recruit_Response", "All right. I will come with you."))
    end
    if type(U().playUISound) == "function" then U().playUISound("UIAchievement") end
    -- Last, so a recruitment that rolls back never leaves a "joined" page behind.
    if SC.FirstMeeting then SC.FirstMeeting.recruited() end
    if SC.Diary and type(SC.Diary.noteRecruited) == "function" then
        pcall(SC.Diary.noteRecruited, actor, player)
    end
    if SC.LifeEvents and SC.LifeEvents.observed then
        SC.LifeEvents.observed("recruited",actor,{participants={U().idOf(actor)},
            targetId="player:local",outcome="joined"})
    end
    return true, "recruited"
end

local function handleDismiss(actor, entry, state, payload, player)
    if SC.FactionRecruitment and type(SC.FactionRecruitment.originForActor) == "function" then
        local origin = SC.FactionRecruitment.originForActor(U().idOf(actor))
        if origin and origin.status == "trial"
            and type(SC.FactionRecruitment.returnNow) == "function" then
            return SC.FactionRecruitment.returnNow(origin.factionId, nil, true)
        end
    end
    -- A dismissal is the player's order, so it ends the companion's own pause,
    -- base job and activity first. The walk away below is ordinary movement,
    -- and the native layer refuses that to a companion pausing between actions
    -- or busy with something, so the order used to fail whenever it came at
    -- one of those moments. Combat, survival and unknown native actions keep
    -- their claim and the dismissal is refused as before.
    if state.order == "base_duty" and SC.BaseWork and type(SC.BaseWork.cancel) == "function" then
        local ok, cancelled, reason = pcall(SC.BaseWork.cancel, actor, "dismissed")
        if not ok or cancelled ~= true then
            return false, "dismiss_rejected:" .. tostring(reason or cancelled)
        end
    end
    local native = SC.NativeActions
    if native and type(native.cancelPacing) == "function" then
        SC.Call.checkedUnless("commands", "dismiss-pacing", "dismissed",
            native.cancelPacing, actor, "dismissed")
    end
    if native and type(native.interruptOwnedActivity) == "function" then
        local ok, interrupted, reason = pcall(native.interruptOwnedActivity, actor, "dismissed")
        if not ok or interrupted ~= true then
            return false, "dismiss_rejected:" .. tostring(reason or interrupted)
        end
    end
    local supervisor = SC.ActionSupervisor
    if supervisor and type(supervisor.current) == "function"
        and type(supervisor.cancel) == "function" and supervisor.current(actor) ~= nil then
        local cancelled, reason = supervisor.cancel(actor, "dismissed",
            supervisor.Priority and supervisor.Priority.PLAYER or 400, false)
        if cancelled ~= true then return false, "dismiss_rejected:" .. tostring(reason) end
    end
    -- The farewell walk heads away from the player. Native movement needs a
    -- direction or a target, and without one it refused every dismissal.
    if not U().move(actor, "walk", { action = "leave_group", dismissed = true, awayFrom = player }) then
        return false, "dismiss_rejected"
    end
    state.recruited = false
    if SC.BaseLife and type(SC.BaseLife.setDuty) == "function" then
        pcall(SC.BaseLife.setDuty, U().idOf(actor), false)
    end
    clearWorkState(state)
    state.order = "dismissed"
    state.anchor = nil
    markCommand(actor, entry, state)
    if SC.Vehicle and type(SC.Vehicle.invalidateManifests) == "function" then
        SC.Vehicle.invalidateManifests()
    end
    if SC.Dialogue and type(SC.Dialogue.say) == "function" then
        SC.Dialogue.say(actor, "team.dismiss", nil, nil,
            { state = state, fallback = U().text("IGUI_SC_Dismiss_Response", "I understand. Take care.") })
    else
        U().say(actor, U().text("IGUI_SC_Dismiss_Response", "I understand. Take care."))
    end
    return true, "dismissed"
end

-- The player asks a refugee waiting at camp to move on. They leave at once,
-- the same way as when their three days are up.
local function handleSendAway(actor, entry, state)
    if state.recruited == true or state.householdRefugee ~= true then return false, "not_a_household_refugee" end
    local hour = SC.HouseholdRefugee and SC.HouseholdRefugee.currentHour()
    if not hour then return false, "household_refugee_time_unavailable" end
    if refugeeHour(state.refugeeLeaveHour) and state.refugeeLeaveHour <= hour then
        return true, "household_refugee_already_leaving"
    end
    state.refugeeLeaveHour = hour
    markCommand(actor, entry, state)
    return true, "household_refugee_sent_away"
end

local function handleSetGroup(actor, entry, state, payload)
    local group = type(payload) == "table" and payload.group or payload
    if group ~= nil and type(group) ~= "string" then return false, "invalid_group" end
    if group == "" then group = nil end
    state.group = group
    markCommand(actor, entry, state)
    return true, "group_set"
end

-- Player-initiated care: preflight the hand-bandage here (a treatable wound, a
-- bandage in the player's inventory, and range), then hand off to SC.PlayerCare to
-- walk the player in and run the timed action. The native queueing lives in
-- SC.PlayerCare (loaded only in-game); without it -- e.g. a headless harness -- the
-- command fails closed rather than pretending to treat.
local function handleBandage(actor, entry, state, payload, player)
    if not player then return false, "player_unavailable" end
    if not SC.Medical or type(SC.Medical.playerBandagePreflight) ~= "function" then
        return false, "medical_unavailable"
    end
    local ready, reason = SC.Medical.playerBandagePreflight(actor, player)
    if not ready then return false, reason or "cannot_bandage" end
    if SC.PlayerCare and type(SC.PlayerCare.queueBandage) == "function" then
        local queued, queueReason = SC.PlayerCare.queueBandage(player, actor)
        return queued == true, queued == true and (queueReason or "bandage_started")
            or (queueReason or "bandage_not_started")
    end
    return false, "ui_unavailable"
end

local orders = SC.OrderRegistry.new()
orders.register("bandage", handleBandage)
orders.register("send_away", handleSendAway)
orders.register("follow", handleFollow)
orders.register("assign_follow_car", handleAssignFollowCar)
orders.register("cancel_follow_car", handleCancelFollowCar)
orders.register("cautious_follow", handleCautiousFollow)
orders.register("stay", handleStay)
orders.register("guard", handleGuard)
orders.register("base_duty", handleBaseDuty)
orders.register("set_base_role", handleSetBaseRole)
orders.register("cook_meal", handleCookMeal)
orders.register("regroup", handleRegroup)
orders.register("retreat", handleRetreat)
orders.register("set_follow_distance", handleFollowDistance)
orders.register("set_scavenge", handleScavenge)
orders.register("set_allow_overload", handleAllowOverload)
orders.register("set_ride_with_player", handleRideWithPlayer)
orders.register("set_work_mode", handleWorkMode)
orders.register("set_move_mode", handleMoveMode)
orders.register("set_combat_doctrine", handleCombatDoctrine)
orders.register("set_weapon_priority", handleWeaponPriority)
orders.register("set_hold_fire", handleHoldFirePolicy)
orders.register("hold_fire", handleHoldFire)
orders.register("fire_at_will", handleFireAtWill)
orders.register("designate_target", handleDesignateTarget)
orders.register("avoid_target", handleAvoidTarget)
orders.register("assign_objective", handleAssignObjective)
orders.register("move_to", handleMoveTo)
orders.register("open_door", function(actor, entry, state, payload, player)
    return handleDoor(actor, entry, state, payload, player, "open_door")
end)
orders.register("close_door", function(actor, entry, state, payload, player)
    return handleDoor(actor, entry, state, payload, player, "close_door")
end)
orders.register("finish_interaction", handleFinishInteraction)
orders.register("check_room", handleCheckRoom)
orders.register("finish_room_check", handleFinishRoomCheck)
orders.register("barricade", handleBarricade)
orders.register("remove_barricade", function(actor, entry, state, payload)
    return handleTargetedWork(actor, entry, state, payload, "remove_barricade")
end)
orders.register("force_open", function(actor, entry, state, payload)
    if SC.Expedition and SC.Expedition.isMember(actor) then
        local object, _, reason = targetedWorkObject(actor, payload, "force_open")
        if not object then return false, reason end
        return SC.Expedition.queueForceEntry(actor, object)
    end
    return handleTargetedWork(actor, entry, state, payload, "force_open")
end)
orders.register("dismantle", function(actor, entry, state, payload)
    return handleTargetedWork(actor, entry, state, payload, "dismantle")
end)
orders.register("finish_work", handleFinishWork)
orders.register("board_vehicle", function(actor, entry, state, payload, player)
    return vehicleAction(actor, entry, state, payload, player, "board_vehicle")
end)
orders.register("hotwire_vehicle", function(actor, entry, state, payload, player)
    if not SC.VehicleHotwire or type(SC.VehicleHotwire.request) ~= "function" then
        return false, "hotwire_unavailable"
    end
    return SC.VehicleHotwire.request(actor,
        type(payload) == "table" and payload.vehicle or nil, player)
end)
orders.register("exit_vehicle", function(actor, entry, state, payload, player)
    return vehicleAction(actor, entry, state, payload, player, "exit_vehicle")
end)
orders.register("open_inventory", handleOpenInventory)
orders.register("open_health", handleOpenHealth)
orders.register("emote", handleEmote)
orders.register("recruit", handleRecruit)
orders.register("dismiss", handleDismiss)
orders.register("set_group", handleSetGroup)
orders.seal()

local function inventorySummary(actor)
    local utility = U()
    local counts = { bandages = 0, food = 0, water = 0, ammunition = 0 }
    local seen = {}
    for _, item in ipairs(utility.inventoryItemsDeep(utility.inventory(actor), 400, 12)) do
        -- Vanilla's inventory pane skips hidden items. Keep the roster count in
        -- step with the inventory the player can actually inspect.
        local hidden, hiddenOk = utility.call(item, "isHidden")
        if not seen[item] and (not hiddenOk or hidden ~= true) then
            seen[item] = true
            local itemType = string.lower(utility.itemType(item))
            local category, categoryOk = utility.call(item, "getCategory")
            category = categoryOk and string.lower(tostring(category)) or ""
            local dressing = SC.Medical and SC.Medical.dressingRank
                and SC.Medical.dressingRank(item, false)
            if dressing and not (SC.PersonalItems and SC.PersonalItems.isProtected(
                    item, actor, "medical_consume")) then
                counts.bandages = counts.bandages + 1
            end
            if category == "food" and (not SC.Needs or not SC.Needs.isSafeFoodItem
                    or SC.Needs.isSafeFoodItem(item)) then counts.food = counts.food + 1 end
            if SC.Needs and SC.Needs.isSafeWaterItem and SC.Needs.isSafeWaterItem(item) then
                counts.water = counts.water + 1
            end
            if string.find(itemType, "ammo", 1, true) or string.find(itemType, "bullet", 1, true)
                or string.find(itemType, "shell", 1, true) then counts.ammunition = counts.ammunition + 1 end
        end
    end
    return counts
end
-- The UI, relationship replies and autonomous requests must agree about bags.
Commands.carriedSupplies = inventorySummary

local function currentActivity(actor, state, public)
    if SC.Encounter and type(SC.Encounter.activity) == "function" then
        local ok, activity = pcall(SC.Encounter.activity, actor, public)
        if ok and activity then return activity end
    end
    if SC.Decision and type(SC.Decision.peek) == "function" then
        local decision = SC.Decision.peek(actor)
        if decision and decision.current and (not public or decision.current ~= "downtime") then
            return decision.current
        end
    end
    if SC.Downtime and type(SC.Downtime.peek) == "function" then
        local downtime = SC.Downtime.peek(actor)
        if downtime and downtime.active then return downtime.active.kind end
    end
    if SC.Combat and type(SC.Combat.peek) == "function" then
        local combat = SC.Combat.peek(actor)
        if combat and combat.active then return combat.lastAction or "combat" end
    end
    return state.order or "idle"
end

local function currentIntent(actor)
    if SC.Decision and type(SC.Decision.peek) == "function" then
        local decision = SC.Decision.peek(actor)
        if decision then return decision.intent or decision.current end
    end
    return nil
end

local function currentSquadPlan(actor)
    local combat = SC.Combat and type(SC.Combat.peek) == "function"
        and SC.Combat.peek(actor) or nil
    local plan = combat and combat.squadPlan or nil
    if type(plan) ~= "table" or U().nowMs() >= (plan.expires or 0) then
        return nil
    end
    if plan.mode == "disengage" then return "Withdrawing together" end
    if plan.mode == "give_ground" then return "Giving ground together" end
    if plan.protected then return "Covering " .. U().nameOf(plan.protected) end
    if plan.target then return "Engaging " .. U().nameOf(plan.target) end
    return nil
end

local function woundSummaries(wounds, player)
    local result = {}
    local doctorPerk = Perks and Perks.Doctor
    local doctorLevel = doctorPerk and tonumber((U().call(player, "getPerkLevel", doctorPerk))) or 0
    local revealStitchReadiness = (doctorLevel or 0) >= 7
    for index = 1, math.min(type(wounds) == "table" and #wounds or 0, 32) do
        local wound = wounds[index]
        local summary = {
            name = wound.name,
            index = wound.index,
            bleeding = wound.bleeding == true,
            bitten = wound.bitten == true,
            infected = wound.infected == true,
            bandaged = wound.bandaged == true,
            dirtyBandage = wound.dirtyBandage == true,
            scratched = wound.scratched == true,
            cut = wound.cut == true,
            deepWound = wound.deepWound == true,
            burned = wound.burned == true,
            fractured = wound.fractured == true,
            healed = wound.healed == true,
            stitched = wound.stitched == true,
            splinted = wound.splinted == true,
            boneHealed = wound.boneHealed == true,
            bullet = wound.bullet == true,
            glass = wound.glass == true,
        }
        if revealStitchReadiness and wound.stitched == true and type(wound.stitchReady) == "boolean" then
            summary.stitchReady = wound.stitchReady
        end
        result[#result + 1] = summary
    end
    return result
end

local function stableSummaryCopy(value, path)
    local copied, reason = strictCopy(value, copyLimits.summary,
        path or "$.commands.summary")
    if reason ~= nil then
        return { unavailable = true, copyError = reason }
    end
    return copied
end

local function describeMotion(actor, state, player, public)
    local vehicleStatus
    if public then
        if SC.Vehicle and SC.Vehicle.isNativeSeated and SC.Vehicle.isNativeSeated(actor) then
            vehicleStatus = { status = "in_vehicle" }
        end
    elseif SC.Vehicle and (type(SC.Vehicle.statusFor) == "function"
        or type(SC.Vehicle.manifestStatus) == "function") then
        local statusMethod = SC.Vehicle.statusFor or SC.Vehicle.manifestStatus
        local ok, value = pcall(statusMethod, actor, player)
        if ok and type(value) == "table" then vehicleStatus = value end
    end
    local scavengeStatus
    if not public and SC.Encounter and type(SC.Encounter.status) == "function" then
        local ok, value = pcall(SC.Encounter.status, actor)
        if ok and type(value) == "table" then scavengeStatus = value end
    end
    local actionSummary
    if SC.ActionSupervisor and type(SC.ActionSupervisor.summary) == "function" then
        local ok, value = pcall(SC.ActionSupervisor.summary, actor, true, public)
        if ok and type(value) == "table" then actionSummary = value end
    end
    local ladder = SC.LadderNavigation and SC.LadderNavigation.status(actor)
    local ladderActivity
    if ladder and ladder.phase == "climbing" then
        ladderActivity = ladder.down and "climb_down_ladder" or "climb_ladder"
    elseif ladder and ladder.phase == "exit" then
        ladderActivity = "clearing_ladder"
    end
    local nativeSeated = vehicleStatus and (vehicleStatus.status == "in_vehicle"
        or vehicleStatus.status == "waiting_safe_exit") or false
    local activity = ladderActivity or actionSummary and actionSummary.active == true
        and actionSummary.action or currentActivity(actor, state, public)
    return activity, actionSummary, vehicleStatus, nativeSeated, scavengeStatus
end

local function publicSummary(id, actor, entry, player)
    if not actor then
        return { id = id, health = 0, alive = false, order = "unavailable", activity = "unavailable" }
    end
    local state = states[actor]
    if not state then
        local saved = entry and entry.state
        local savedOrder = saved and saved.order
        local data = rawModData(actor)
        local recruited = entry and entry.recruited
        if recruited == nil and data then recruited = data.SC_Recruited end
        local flatOrder = entry and type(entry.order) == "string" and entry.order or nil
        local order = data and data.SC_Order
        if order == nil then order = flatOrder or (savedOrder and savedOrder.current)
            or (recruited and "follow" or "wander") end
        state = { order = order }
    end
    local health = U().nativeHealth(actor)
    local activity, actionSummary, vehicleStatus = describeMotion(actor, state, player, true)
    return { id = id, actor = actor, order = state.order, activity = activity,
        health = health, alive = not U().isDead(actor) and health > 0,
        actionSummary = actionSummary, vehicleStatus = vehicleStatus }
end

-- Read-only query in the behavioral sense: it does not create command state,
-- write mod data, reserve objects, move actors, or change any subsystem.
function Commands.describe(companionId, player, public)
    local actor, entry = U().resolveActor(companionId)
    if public then return publicSummary(companionId, actor, entry, player) end
    if not actor then
        return {
            id = companionId,
            name = U().text("UI_SC_UnknownCompanion", "Unknown companion"),
            actor = nil,
            health = 0,
            hunger = nil,
            thirst = nil,
            distance = math.huge,
            order = "unavailable",
            activity = "unavailable",
            combatMode = "defensive",
            combatDoctrine = teamDoctrineForPlayer(player),
            holdFire = true,
            followDistance = U().config("followDistance"),
            scavenge = false,
            allowOverload = false,
            rideWithPlayer = true,
            workMode = "auto",
            group = nil,
            bond = 0,
            morale = 0,
            stress = 0,
            relationshipTier = "cautious",
            mood = "steady",
            currentNeed = "unavailable",
            recentMemory = U().text("IGUI_SC_Memory_None", "I do not have much to say about that yet."),
            profession = U().text("UI_SC_Value_Unknown", "Unknown"),
            aptitude = U().text("UI_SC_Value_Unknown", "Unknown"),
            backgroundLabel = U().text("UI_SC_Value_Unknown", "Unknown"),
            timeTogetherHours = 0,
            knoxInfected = false,
            knox = U().text("UI_SC_Status_Unavailable", "Unavailable"),
            status = U().text("UI_SC_Status_Unavailable", "Unavailable"),
            alive = false,
            available = false,
        }
    end
    local state = states[actor] or snapshotState(actor, entry)
    local affiliation = SC.Factions and type(SC.Factions.affiliation) == "function"
        and SC.Factions.affiliation(entry or actor) or nil
    local alive = not U().isDead(actor) and U().nativeHealth(actor) > 0
    local medical
    if SC.Medical and type(SC.Medical.assess) == "function" then
        local ok, value = pcall(SC.Medical.assessCached or SC.Medical.assess, actor)
        if ok then medical = value end
    end
    medical = medical or { health = U().nativeHealth(actor), wounds = {}, woundCount = 0, knoxInfected = false, infectionLevel = 0 }
    local performance = SC.Performance
    local inventoryStarted = performance and type(performance.preciseNowMs) == "function"
        and performance.preciseNowMs() or nil
    local supplies = inventorySummary(actor)
    if inventoryStarted and type(performance.record) == "function" then
        performance.record("ui.inventory-summary", nil,
            math.max(0, performance.preciseNowMs() - inventoryStarted))
    end
    local logisticsStarted = performance and type(performance.preciseNowMs) == "function"
        and performance.preciseNowMs() or nil
    local load
    if SC.Logistics and type(SC.Logistics.roleOf) == "function" then
        local ok, role = pcall(SC.Logistics.roleOf, actor)
        if ok then
            local loadOk, weight, capacity, ratio = pcall(U().carryLoad, actor)
            if loadOk then
                load = { role = role, weight = weight,
                    capacity = capacity, ratio = ratio }
            end
        end
    end
    if logisticsStarted and type(performance.record) == "function" then
        performance.record("ui.logistics-audit", nil,
            math.max(0, performance.preciseNowMs() - logisticsStarted))
    end
    local status = SC.Medical and type(SC.Medical.statusText) == "function"
        and SC.Medical.statusText(actor, medical) or (alive and "Stable" or "Dead")
    local knox = medical.knoxInfected
        and (U().text("UI_SC_Status_Knox", "Knox symptoms") .. " (" .. tostring(math.floor(medical.infectionLevel or 0)) .. "%)")
        or U().text("UI_SC_Status_NoKnox", "No Knox symptoms")
    local relationship = {}
    local relationshipStarted = performance and type(performance.preciseNowMs) == "function"
        and performance.preciseNowMs() or nil
    if SC.Relationship and type(SC.Relationship.summary) == "function" then
        relationship = SC.Relationship.summary(actor, state, {
            health = medical.health,
            hunger = U().characterStatValue(actor, "HUNGER", 0),
            thirst = U().characterStatValue(actor, "THIRST", 0),
            fatigue = U().characterStatValue(actor, "FATIGUE", nil),
            woundCount = medical.woundCount,
            supplies = supplies,
            ammunition = supplies.ammunition,
            knox = knox,
            knoxInfected = medical.knoxInfected == true,
        }) or {}
    end
    if relationshipStarted and type(performance.record) == "function" then
        performance.record("ui.relationship-summary", nil,
            math.max(0, performance.preciseNowMs() - relationshipStarted))
    end
    local autonomy = {}
    if SC.Autonomy and type(SC.Autonomy.summary) == "function" then
        local ok, value = pcall(SC.Autonomy.summary, actor)
        if ok and type(value) == "table" then autonomy = value end
    end
    local activity, actionSummary, vehicleStatus, nativeSeated, scavengeStatus = describeMotion(actor, state, player, false)
    local result = {
        id = companionId,
        name = U().nameOf(actor),
        actor = actor,
        health = medical.health,
        hunger = U().characterStatValue(actor, "HUNGER", 0),
        thirst = U().characterStatValue(actor, "THIRST", 0),
        endurance = U().characterStatValue(actor, "ENDURANCE", nil),
        fatigue = U().characterStatValue(actor, "FATIGUE", nil),
        distance = player and U().distance(actor, player) or math.huge,
        order = state.order,
        activity = activity,
        actionSummary = actionSummary,
        intent = currentIntent(actor),
        combatPlan = currentSquadPlan(actor),
        combatMode = state.combatMode,
        combatDoctrine = state.combatDoctrine,
        holdFire = state.holdFire,
        followFanOut = teamFollowFanOutForPlayer(player),
        followDistance = state.followDistance,
        scavenge = state.scavenge,
        scavengeStatus = scavengeStatus,
        allowOverload = state.allowOverload,
        rideWithPlayer = state.rideWithPlayer,
        followCarSqlId = state.followCarSqlId,
        vehicleStatus = vehicleStatus,
        workMode = state.workMode,
        group = state.group,
        knox = knox,
        knoxInfected = medical.knoxInfected == true,
        status = status,
        alive = alive,
        -- Neutral encounters are still available for conversation/recruitment.
        -- Individual team commands apply their own recruited-only gate.
        available = alive and (U().squareOf(actor) ~= nil or nativeSeated),
        recruited = state.recruited,
        factionId = affiliation and affiliation.factionId or state.factionId,
        factionRole = affiliation and affiliation.role or state.factionRole,
        factionStanding = affiliation and affiliation.standing or nil,
        factionMember = affiliation ~= nil or state.factionId ~= nil,
        moveMode = state.moveMode,
        moveModeVersion = state.moveModeVersion,
        weaponPriority = state.weaponPriority,
        wounds = woundSummaries(medical.wounds, player),
        woundCount = medical.woundCount,
        supplies = supplies,
        ammunition = supplies.ammunition,
        loadWeight = load and load.weight or nil,
        loadCapacity = load and load.capacity or nil,
        loadRatio = load and load.ratio or nil,
        loadRole = load and load.role or nil,
        equippedWeapon = (function()
            local primary, primaryOk = U().call(actor, "getPrimaryHandItem")
            return primaryOk and primary and U().itemName(primary) or nil
        end)(),
        personality = state.personality,
        personalityProfile = stableSummaryCopy(state.personalityProfile,
            "$.commands.summary.personalityProfile"),
        profession = relationship.profession,
        aptitude = relationship.aptitude,
        backgroundLabel = relationship.backgroundLabel,
        trust = state.trust,
        bond = relationship.bond or state.bond,
        morale = relationship.morale or state.morale,
        stress = relationship.stress or state.stress,
        relationshipTier = relationship.relationshipTier or "cautious",
        relationshipProgress = relationship.progress,
        relationshipReasons = relationship.reasons,
        helpFoodMultiplier = relationship.helpFoodMultiplier,
        helpWaterMultiplier = relationship.helpWaterMultiplier,
        mood = autonomy.grief and "grieving" or relationship.mood or "steady",
        currentNeed = relationship.currentNeed or "ready",
        recentMemory = relationship.recentMemory,
        stressResponse = autonomy.stressResponse,
        stressResponseLabel = autonomy.stressResponseLabel,
        joyResponse = autonomy.joyResponse,
        joyResponseLabel = autonomy.joyResponseLabel,
        boredom = autonomy.boredom,
        topThoughts = stableSummaryCopy(autonomy.topThoughts, "$.commands.summary.topThoughts"),
        currentExpectation = autonomy.currentExpectation,
        activeEpisode = autonomy.activeEpisode,
        inspiration = autonomy.inspiration,
        pendingRequest = stableSummaryCopy(autonomy.pendingRequest,
            "$.commands.summary.pendingRequest"),
        grief = stableSummaryCopy(autonomy.grief, "$.commands.summary.grief"),
        lossCount = tonumber(autonomy.lossCount) or 0,
        background = stableSummaryCopy(relationship.background or state.background,
            "$.commands.summary.background"),
        timeTogetherHours = relationship.timeTogetherHours or 0,
        -- Only a bounded count belongs in the roster summary: the full memories
        -- array is nested one level deeper than the summary's maxDepth and grows
        -- past its value budget, so copying it threw "stable value limit exceeded"
        -- on every UI refresh once a companion had ~13 memories (breaking that
        -- roster entry). No summary consumer read the array -- the memory view uses
        -- state.memories directly -- so expose just the count.
        memoryCount = type(state.memories) == "table" and #state.memories or 0,
        lastDowntime = stableSummaryCopy(state.lastDowntime,
            "$.commands.summary.lastDowntime"),
        objectives = nil,
        possessions = nil,
    }
    if SC.Journal and type(SC.Journal.build) == "function" then
        result.journal = SC.Journal.build(actor, state, result)
        result.objectives = stableSummaryCopy(result.journal.objective,
            "$.commands.summary.objectives")
        result.possessions = {
            keepsake = stableSummaryCopy(result.journal.keepsake,
                "$.commands.summary.possessions.keepsake"),
        }
    end
    return result
end

local conversationActions = {
    power_night = true,
    doing = true,
    status = true,
    needs = true,
    memory = true,
    background = true,
    opinion = true,
    relationship = true,
    encourage = true,
    praise = true,
    plans = true,
}

local recruitedConversationActions = {
    encourage = true,
    praise = true,
}

local function commitDetached(actor, entry, staged)
    local storage = snapshotStorage(actor, entry)
    local saved = pcall(writeStable, actor, entry, staged)
    if not saved then
        restoreStorage(actor, entry, storage)
        return false
    end
    states[actor] = staged
    return true
end

function Commands.rememberStory(actor, entry, source, line)
    local current = states[actor] or stateFor(actor, entry)
    local staged = copyCommandState(current)
    if not staged then return false end
    SC.Relationship.rememberStory(staged, source, line)
    return commitDetached(actor, entry, staged)
end

local function noteStoryTold(actor, entry, receipt)
    local current = states[actor]
    local staged = current and copyCommandState(current)
    if staged and SC.Relationship.markStoryTold(staged, receipt) then
        commitDetached(actor, entry, staged)
    end
end

local function commitConversation(actor, entry, state, id, action, player)
    if recruitedConversationActions[action] and not state.recruited then
        return false, "not_recruited"
    end
    if not SC.Relationship or type(SC.Relationship.respond) ~= "function" then
        return false, "relationship_unavailable"
    end
    local description = Commands.describe(id, player)
    local staged, copyReason = copyCommandState(state)
    if not staged then return false, "command_state_copy_failed:" .. tostring(copyReason) end
    local storageBefore = snapshotStorage(actor, entry)
    local ok, sentence, emote, changed, reason, speechReceipt = pcall(
        SC.Relationship.respond, action, actor, player, staged, description)
    if not ok or type(sentence) ~= "string" or sentence == "" then
        restoreStorage(actor, entry, storageBefore)
        return false, ok and (reason or "conversation_rejected") or sentence
    end
    if changed == true then
        local persisted, persistenceReason = pcall(writeStable, actor, entry, staged)
        if not persisted then
            restoreStorage(actor, entry, storageBefore)
            return false, persistenceReason
        end
        local trustBefore, bondBefore = state.trust, state.bond
        states[actor] = staged
        state = staged
        Commands.reportRelationship(actor, trustBefore, bondBefore)
    end
    if changed == true and (action == "praise" or action == "background" or action == "encourage")
        and SC.Diary and type(SC.Diary.noteConversation) == "function" then
        pcall(SC.Diary.noteConversation, actor, player, action, state)
    end
    if action == "encourage" and changed == true and SC.LifeEvents
        and type(SC.LifeEvents.emit) == "function" then
        SC.LifeEvents.emit("encouraged", {
            sourceId = "player:local", participants = { U().idOf(actor) },
        })
    end
    if action == "encourage" and SC.Autonomy and type(SC.Autonomy.offerSupport) == "function" then
        pcall(SC.Autonomy.offerSupport, actor)
    end
    if action == "status" and not (SC.UI and SC.UI.instance
        and SC.UI.instance.selectedTab == "talk") then
        if not callUI("showStatus", description) then callUI("open", "Overview", id, description) end
        return true, sentence, emote
    end
    if action == "memory" and not (SC.UI and SC.UI.instance
        and SC.UI.instance.selectedTab == "talk") then
        callUI("showMemory", id, state.memories)
    end
    return true, sentence, emote, speechReceipt
end

local function showConversation(actor, entry, state, id, action, player)
    if recruitedConversationActions[action] and not state.recruited then
        return false, "not_recruited"
    end
    if not U().isValidActor(player) or not U().sameFloor(actor, player) then
        return false, "conversation_partner_unavailable"
    end
    if U().distance(actor, player) > 16 then
        return false, "UI_SC_Disabled_TooFar"
    end
    if not SC.Positioning or type(SC.Positioning.beginConversation) ~= "function" then
        return false, "positioning_unavailable"
    end
    local function onReady()
        if not U().isValidActor(actor) or not U().isValidActor(player)
            or not U().sameFloor(actor, player) then
            return false
        end
        if not SC.Navigation or type(SC.Navigation.conversationAccess) ~= "function"
            or not SC.Navigation.conversationAccess(actor, player) then
            return false
        end
        if SC.Expedition and SC.Expedition.isMember(actor) then
            return false
        end
        if SC.Interaction and type(SC.Interaction.state) == "function" then
            local session = SC.Interaction.state(id)
            if session.action ~= action or session.state ~= "approaching" then
                return false
            end
        end
        local accepted, result, emote, speechReceipt = commitConversation(actor, entry,
            stateFor(actor, entry), id, action, player)
        if accepted and type(emote) == "string" and SC.Positioning
            and type(SC.Positioning.activeConversation) == "function" then
            local conversation = SC.Positioning.activeConversation(actor)
            if conversation then conversation.emote = emote end
        end
        local transcriptAccepted = SC.Interaction
            and SC.Interaction.finish(id, action, accepted and result or nil,
                not accepted and result or nil) == true
        if accepted then
            local emitted = SC.Dialogue and type(SC.Dialogue.emitResolved) == "function"
                and SC.Dialogue.emitResolved(actor, speechReceipt and speechReceipt.topic or "conversation." .. action, result, {
                    transcriptAccepted = transcriptAccepted,
                    recall = speechReceipt and speechReceipt.known == true,
                    evidence = speechReceipt,
                    packetProof = speechReceipt and speechReceipt.packetProof,
                })
            if not emitted then accepted = false end
            if emitted and speechReceipt then
                if speechReceipt.storySource then
                    noteStoryTold(actor, entry, speechReceipt)
                else
                    if SC.Recall then SC.Recall.note(actor, speechReceipt) end
                    if SC.DeepBackground then SC.DeepBackground.commit(actor, speechReceipt) end
                end
            end
        end
        if action == "status" and accepted then
            callUI("refreshTalk", id)
        elseif SC.UI and type(SC.UI.refresh) == "function" then
            SC.UI.refresh()
        end
        return accepted == true
    end
    local function onCancel(reason)
        if SC.Interaction then SC.Interaction.finish(id, action, nil, reason) end
        if SC.UI and type(SC.UI.refresh) == "function" then SC.UI.refresh() end
    end
    local accepted, reason = SC.Positioning.beginConversation(actor, player, {
        action = action, stress = state.stress, timeoutMs = 30000, allowInPlaceReply = true,
        onReady = onReady, onCancel = onCancel,
    })
    if accepted ~= true then return false, reason end
    if SC.Interaction then SC.Interaction.begin(id, action) end
    return true, "conversation_approaching"
end

-- Only commands which transfer physical control preempt the driving lease.
-- Conversation and policy/read-only controls retain a companion's wheel.
local driveControlCommands = {
    follow = true, cautious_follow = true, stay = true, guard = true,
    regroup = true, retreat = true, move_to = true, base_duty = true, set_base_role = true,
    open_door = true, close_door = true, check_room = true,
    barricade = true, remove_barricade = true, dismantle = true, force_open = true,
    board_vehicle = true, exit_vehicle = true, dismiss = true, recruit = true,
    open_health = true, bandage = true, faction_membership = true,
    assign_follow_car = true, cancel_follow_car = true,
}
local convoyClearingCommands = {
    follow = true, cautious_follow = true, stay = true, guard = true,
    regroup = true, retreat = true, move_to = true, base_duty = true,
    board_vehicle = true, exit_vehicle = true, dismiss = true,
}

local function preemptDrivingForOrder(actor, command, addon)
    if not (addon or driveControlCommands[command]) or not SC.Driving
        or type(SC.Driving.stop) ~= "function" then return true end
    local called, stopped, why = pcall(SC.Driving.stop, actor, "player_order")
    if not called or stopped ~= true then
        return false, "drive_release_failed:" .. tostring(called and why or stopped)
    end
    return true
end

-- A home recall is owned by the expedition until the complete crew assembles.
-- Consume the order here; applying Follow to even one actor would split that
-- ownership. Mixed target sets are refused before either transaction mutates.
local function homeRecallForMembers(members, command, player, atomic)
    local home = SC.HomeTrip
    if not home or type(home.isMemberId) ~= "function" then return false end
    local count = 0
    for _, member in ipairs(members) do
        if home.isMemberId(member.id) then count = count + 1 end
    end
    if count == 0 then return false end
    local prefix = atomic and "group_prevalidation:" or ""
    if command ~= "follow" and command ~= "regroup" then
        return true, false, prefix .. "home_recall_first", {}
    end
    if count ~= #members then return true, false, prefix .. "home_mixed_group", {} end
    -- Validate the entire fixed set before asking its owner to stage recall.
    for _, member in ipairs(members) do
        local actor, entry, reason = resolve(member.id)
        if not actor then return true, false, prefix .. tostring(reason), {} end
        local current = states[actor] or stateFor(actor, entry)
        if current.recruited ~= true then return true, false, prefix .. "not_recruited", {} end
    end
    local allowed, reason = home.canRecall(player)
    if allowed ~= true then return true, false, prefix .. tostring(reason or "home_out_of_earshot"), {} end
    local accepted, issue = home.cancel(player)
    local results = {}
    for _, member in ipairs(members) do
        results[#results + 1] = { id = member.id, ok = accepted == true, reason = issue }
    end
    if accepted == true and player then
        local message = type(getText) == "function" and getText("UI_SC_HomeTrip_CalledOff")
            or "UI_SC_HomeTrip_CalledOff"
        U().call(player, "setHaloNote", message)
    end
    return true, accepted == true, issue, results
end

local function publishOrderChange(id, previousOrder, previousSerial, current)
    local lifecycle = SC.Lifecycle
    if current and lifecycle and lifecycle.has("order.changed")
        and current.commandSerial ~= previousSerial and current.order ~= previousOrder then
        lifecycle.notify("order.changed", {
            companion = id, order = current.order,
            previous = previousOrder, serial = current.commandSerial,
        })
    end
end

-- Faction recruitment uses the same event after the command and faction
-- commits agree. Rollback and restore use the transition without publishing.
Commands._publishOrderChange = publishOrderChange

-- Stay inside a camp starts base duty. Add-on orders can also start travel.
local movementOrders = {
    follow = true, cautious_follow = true, stay = true, guard = true,
    move_to = true, regroup = true, retreat = true, assign_follow_car = true,
    base_duty = true, set_base_role = true, cook_meal = true, assign_objective = true,
    designate_target = true, avoid_target = true, check_room = true,
    open_door = true, close_door = true, barricade = true, remove_barricade = true,
    force_open = true, dismantle = true, board_vehicle = true, exit_vehicle = true,
    hotwire_vehicle = true, dismiss = true, send_away = true, recruit = true,
}

local function blocksOrder(actor, command)
    if not SC.Rescue or not SC.Rescue.blocksMovement(actor) then return false end
    return movementOrders[command] or SC.OrderRegistry.resolveAddonOrder
        and SC.OrderRegistry.resolveAddonOrder(command) ~= nil
end

Commands.blocksOrder = blocksOrder

local function blockedMember(members, command)
    for _, member in ipairs(members) do
        if blocksOrder(member.actor, command) then return true end
    end
    return false
end

local function issueOne(companionId, command, payload, player, retryPending, sendAway)
    local actor, entry, reason = resolve(companionId)
    if not actor then return false, reason end
    if SC.CompanionLife and SC.CompanionLife.ownsDeparture(entry) and not sendAway
        and not conversationActions[command] then return false, "companion_unavailable" end
    -- Someone on an add-on's escort takes no orders until it ends.
    if SC.PeopleEscort and SC.PeopleEscort.isEscorted(entry) and not conversationActions[command] then
        return false, "person_escorted"
    end
    if blocksOrder(actor, command) then return false, "cannot_walk" end
    local handled, recalled, recallReason = homeRecallForMembers({ { id = companionId } }, command, player, false)
    if handled then return recalled, recallReason end
    if SC.TraderVisits and SC.TraderVisits.isActor(actor) then return false, "trader_is_visiting" end
    if SC.TaxiService and type(SC.TaxiService.isDriver) == "function"
        and SC.TaxiService.isDriver(actor) == true then
        return false, "taxi_driver_not_recruitable"
    end
    if SC.BaseWatch and SC.BaseWatch.isRemoteResident
        and SC.BaseWatch.isRemoteResident(actor, player) then
        return false, "base_watch_radio_required"
    end
    local radioAuthorized = SC.Expedition
        and SC.Expedition.radioCommandAuthorized(actor, command, payload, player)
    -- Test-build boundary: watching an AI leader in co-op slot 1 must not
    -- convert the ordinary Orders UI, hand signs or whistle into remote control.
    -- A separate native-radio receive proof must authorize any new order.
    if SC.Expedition and SC.Expedition.isMember(actor)
        and not radioAuthorized then
        return false, "expedition_leader_radio_required"
    end
    if SCSplitScreenProbe ~= nil then
        local checked, isLeader = pcall(SCSplitScreenProbe.isLeader, actor)
        if checked and isLeader == true and not radioAuthorized then
            if SC.BaseWatch and SC.BaseWatch.isLeader(actor) then
                return false, "base_watch_leader_on_duty"
            end
            return false, "expedition_leader_radio_required"
        end
    end
    if type(command) ~= "string" then return false, "invalid_command" end
    local state = stateFor(actor, entry)
    if state.factionId ~= nil or type(entry) == "table" and entry.factionId ~= nil then
        return false, "faction_members_use_faction_interactions"
    end
    if conversationActions[command] then
        return showConversation(actor, entry, state, companionId, command, player)
    end
    local handler = orders.resolve(command)
    local addon = not handler and SC.OrderRegistry.resolveAddonOrder and SC.OrderRegistry.resolveAddonOrder(command)
    if not handler and not addon then return false, "unsupported_command" end
    if not state.recruited and command ~= "recruit" and command ~= "dismiss"
        and command ~= "open_health" and command ~= "send_away" then return false, "not_recruited" end
    local intent
    if addon then
        local failure
        intent, failure = SC.OrderRegistry.prepareAddonOrder(addon, companionId, payload)
        if not intent then return false, failure end
        if SC.Rescue and SC.Rescue.blocksMovement(actor) then return false, "cannot_walk" end
    end
    local before, copyReason = copyCommandState(state)
    if not before then return false, "command_state_copy_failed:" .. tostring(copyReason) end
    local storageBefore = snapshotStorage(actor, entry)
    if (addon or driveControlCommands[command]) and state.workTarget and state.workTarget.kind == "force_open"
        and SC.ForceEntry then
        local stopped, why = SC.ForceEntry.cancel(actor, "force_open_new_order")
        if stopped ~= true then return false, why end
    end
    local driveReleased, driveReason = preemptDrivingForOrder(actor, command, addon)
    if not driveReleased then return false, driveReason end
    local held = relationshipHeld[actor]
    relationshipHeld[actor] = true
    local ok, a, b, c = U().safeSubsystem("commands", actor, function()
        if intent then return setOrder(actor, entry, state, command, intent.anchor or actor,
            { addonIntent = intent }) end
        return handler(actor, entry, state, payload, player)
    end)
    relationshipHeld[actor] = held
    if not ok or a ~= true then
        states[actor] = before
        restoreStorage(actor, entry, storageBefore)
        if not ok then return false, a end
        if incompleteDutyRollback(b) then
            pendingBaseOrders[actor] = nil
            return false, b
        end
        if not retryPending and c == "base_duty_release"
            and b ~= "base_watch_leader_on_duty" and before.order == "base_duty" then
            local now = U().nowMs()
            local previous = pendingBaseOrders[actor]
            if not previous or previous.command ~= command or type(payload) == "table"
                or previous.serial ~= before.commandSerial or now >= previous.deadline then
                pendingBaseOrders[actor] = { id = companionId, command = command,
                    payload = type(payload) == "table" and U().copyShallow(payload) or payload,
                    player = player, serial = before.commandSerial, deadline = now + 20000,
                    nextAt = now + 500, reason = b }
            else previous.reason = b end
            return true, "base_order_pending", b
        end
        return false, b
    end
    if addon or driveControlCommands[command] or command == "hotwire_vehicle" then
        pendingBaseOrders[actor] = nil
    end
    -- A faction-trial return commits a detached replacement state. Continue
    -- its accepted transaction, rather than persisting the old trial state.
    state = states[actor] or state
    if not held then Commands.reportRelationship(actor, before.trust, before.bond) end
    if (addon or convoyClearingCommands[command]) and state.followCarSqlId ~= nil then
        state.followCarSqlId = nil
        -- The handler already recorded this command and cancelled its old
        -- owner. Persist the convoy option without issuing a second command.
        writeStable(actor, entry, state)
        if SC.Convoy then SC.Convoy.release(actor, "new_player_order") end
        if SC.Vehicle and SC.Vehicle.invalidateManifests then
            SC.Vehicle.invalidateManifests()
        end
    end
    if SC.Positioning and type(SC.Positioning.cancelConversation) == "function" then
        SC.Positioning.cancelConversation(actor, "conversation_interrupted_by_order")
    end
    if command ~= "hotwire_vehicle" and SC.VehicleHotwire
        and type(SC.VehicleHotwire.cancel) == "function" then
        SC.VehicleHotwire.cancel(actor, "new_player_order")
    end
    if SC.Guidance then
        if command=="recruit" and before.recruited~=true then
            SC.Guidance.report("recruited",{actor=actor,player=player})
        elseif before.recruited==true and (command=="follow" or command=="stay"
            or command=="retreat" or command=="regroup" or command=="guard") then
            SC.Guidance.report("ordered",{actor=actor})
        end
    end
    local lifecycle = SC.Lifecycle
    if lifecycle then
        if b == "recruited" and not before.recruited then
            if SC.PeopleStrangers then SC.PeopleStrangers.recruited(entry) end
            lifecycle.publishRecruitment(companionId, nil, entry.source, entry.key)
        elseif b == "dismissed" and before.recruited and not sendAway then
            lifecycle.publishDeparture(companionId, "dismissed", entry.source, before.folk)
        end
        if b ~= "returned_home" then
            publishOrderChange(companionId, before.order, before.commandSerial, state)
        end
    end
    return a, b, c
end

local function groupPayload(payload)
    if type(payload) ~= "table" then return payload end
    local copy = {}
    for key, value in pairs(payload) do
        if key ~= "scope" and key ~= "group" then copy[key] = value end
    end
    return copy
end

local function validatePayload(command, payload, addon)
    if addon then return addon.groupable, "non_groupable" end
    if OrderContract.group(command) ~= "atomic" then return false, "non_groupable" end
    if command == "set_follow_distance" then
        local value = type(payload) == "table" and payload.distance or payload
        if not followDistances[tonumber(value)] then return false, "invalid_follow_distance" end
    elseif command == "set_scavenge" or command == "set_allow_overload"
        or command == "set_ride_with_player" or command == "set_hold_fire" then
        local value = payload
        if type(payload) == "table" then value = payload.enabled end
        if type(value) ~= "boolean" then return false, "invalid_boolean" end
    elseif command == "set_move_mode" then
        local value = type(payload) == "table" and payload.mode or payload
        if not moveModes[value] then return false, "invalid_move_mode" end
    elseif command == "set_work_mode" then
        local value = type(payload) == "table" and payload.mode or payload
        if not workModes[value] then return false, "invalid_work_mode" end
    elseif command == "set_combat_doctrine" then
        local value = type(payload) == "table"
            and (payload.doctrine or payload.mode) or payload
        if not combatDoctrines[value] then return false, "invalid_combat_doctrine" end
    elseif command == "set_weapon_priority" then
        local value = type(payload) == "table" and payload.priority or payload
        if not weaponPriorities[value] then return false, "invalid_weapon_priority" end
    elseif command == "set_base_role" then
        local value = type(payload) == "table" and payload.role or payload
        if not SC.BaseLife or not SC.BaseLife.ROLES[value] then
            return false, "invalid_base_role"
        end
    end
    return true
end

local function groupMembers(group)
    local members = {}
    for _, actor in ipairs(U().registryLiving(U().config("maxCompanions"))) do
        local state = states[actor] or snapshotState(actor)
        if state.recruited and state.group == group then
            members[#members + 1] = { actor = actor, id = U().idOf(actor), state = state }
        end
    end
    table.sort(members, function(a, b) return tostring(a.id) < tostring(b.id) end)
    return members
end

local function teamMembers()
    local members = {}
    for _, actor in ipairs(U().registryLiving(U().config("maxCompanions"))) do
        local state = states[actor] or snapshotState(actor)
        if state.recruited then
            members[#members + 1] = { actor = actor, id = U().idOf(actor), state = state }
        end
    end
    table.sort(members, function(a, b) return tostring(a.id) < tostring(b.id) end)
    return members
end

copyCommandState = function(state)
    local copy = U().copyShallow(state)
    if state.anchor then copy.anchor = U().copyShallow(state.anchor) end
    if state.formerBandit then copy.formerBandit = U().copyShallow(state.formerBandit) end
    if state.tacticalTarget then copy.tacticalTarget = U().copyShallow(state.tacticalTarget) end
    if state.pendingInteraction then copy.pendingInteraction = U().copyShallow(state.pendingInteraction) end
    if state.workTarget then copy.workTarget = U().copyShallow(state.workTarget) end
    local fields = {
        { "personalityProfile", copyLimits.profile },
        { "memories", copyLimits.memories },
        { "background", copyLimits.background },
        { "care", copyLimits.care },
        { "reveals", copyLimits.reveals },
        { "ritual", copyLimits.ritual },
        { "tales", copyLimits.tales },
        { "flavor", copyLimits.flavor },
        { "objectives", copyLimits.objectives },
        { "possessions", copyLimits.possessions },
        { "lastDowntime", copyLimits.downtime },
    }
    for _, specification in ipairs(fields) do
        local key, limit = specification[1], specification[2]
        if state[key] ~= nil then
            local copied, reason = strictCopy(state[key], limit, "$.commands." .. key)
            if reason ~= nil then return nil, reason end
            copy[key] = copied
        end
    end
    return copy
end

local function issueMemberSetAtomic(members, command, payload, player)
    local cleanPayload = groupPayload(payload)
    local addon = SC.OrderRegistry.resolveAddonOrder and SC.OrderRegistry.resolveAddonOrder(command)
    local valid, validationReason = validatePayload(command, cleanPayload, addon)
    if not valid then return false, validationReason, {} end
    if #members == 0 then return true, "issued", {} end
    if blockedMember(members, command) then return false, "cannot_walk", {} end
    local handled, recalled, recallReason, recallResults = homeRecallForMembers(members, command, player, true)
    if handled then return recalled, recallReason, recallResults end

    -- Resolve and validate the complete target set before changing any member.
    local plans = {}
    for _, member in ipairs(members) do
        local actor, entry, reason = resolve(member.id)
        if not actor then return false, reason, {} end
        if SC.BaseWatch and SC.BaseWatch.isRemoteResident
            and SC.BaseWatch.isRemoteResident(actor, player) then
            return false, "group_prevalidation:base_watch_radio_required", {}
        end
        if SC.Expedition and SC.Expedition.isMember(actor) then
            return false, "group_prevalidation:expedition_leader_radio_required", {}
        end
        if SCSplitScreenProbe ~= nil then
            local checked, isLeader = pcall(SCSplitScreenProbe.isLeader, actor)
            if checked and isLeader == true then
                return false, "group_prevalidation:expedition_leader_radio_required", {}
            end
        end
        local current = states[actor] or stateFor(actor, entry)
        if not current.recruited then return false, "not_recruited", {} end
        if addon and (current.factionId ~= nil or SC.CompanionLife and SC.CompanionLife.ownsDeparture(entry)) then
            return false, "group_prevalidation:companion_unavailable", {}
        end
        if addon and SC.Driving and SC.Driving.ownsControl and SC.Driving.ownsControl(actor) then
            return false, "group_prevalidation:driver_has_control", {}
        end
        local before, beforeReason = copyCommandState(current)
        if not before then
            return false, "group_prevalidation:command_state_copy_failed:"
                .. tostring(beforeReason), {}
        end
        local staged, stagedReason = copyCommandState(current)
        if not staged then
            return false, "group_prevalidation:command_state_copy_failed:"
                .. tostring(stagedReason), {}
        end
        plans[#plans + 1] = {
            actor = actor,
            id = member.id,
            entry = entry,
            before = before,
            storage = snapshotStorage(actor, entry),
            staged = staged,
        }
    end

    -- Apply every reversible order to detached state first. No persistence,
    -- navigation, actor action, or downtime cancellation occurs in this phase.
    local results = {}
    for _, plan in ipairs(plans) do
        groupStaging = true
        groupCurrentPlan = plan
        local ok, accepted, reason
        if addon then
            ok, accepted, reason = pcall(function()
                local intent, failure = SC.OrderRegistry.prepareAddonOrder(addon, plan.id, cleanPayload)
                if not intent then return false, failure end
                return setOrder(plan.actor, plan.entry, plan.staged, command,
                    intent.anchor or plan.actor, { addonIntent = intent })
            end)
        else
            ok, accepted, reason = pcall(orders.resolve(command),
                plan.actor, plan.entry, plan.staged, cleanPayload, player)
        end
        groupCurrentPlan = nil
        groupStaging = false
        if addon and blockedMember(plans, command) then return false, "cannot_walk", {} end
        if not ok or accepted ~= true then
            local failure = ok and reason or accepted
            results[#results + 1] = { id = plan.id, ok = false, reason = failure }
            return false, "group_prevalidation:" .. tostring(failure), results
        end
        if plan.baseAssignment then
            if not SC.BaseLife or type(SC.BaseLife.snapshotResident) ~= "function" then
                return false, "group_prevalidation:resident_snapshot_unavailable", results
            end
            if type(SC.BaseLife.restoreResident) ~= "function" then
                return false, "group_prevalidation:resident_restore_unavailable", results
            end
            local snapshot, snapshotReason = SC.BaseLife.snapshotResident(plan.id)
            if snapshot == nil then
                return false, "group_prevalidation:" .. tostring(snapshotReason), results
            end
            plan.residentSnapshot = snapshot
        end
        results[#results + 1] = { id = plan.id, ok = true, reason = reason }
    end

    -- Check duty changes and their job receipts before persisting any member.
    -- Resident snapshots only cover role and duty for commit rollback.
    for index, plan in ipairs(plans) do
        if plan.before.order == "base_duty" and plan.staged.order ~= "base_duty" then
            plan.releaseDuty = true
            if not SC.BaseLife or type(SC.BaseLife.setDuty) ~= "function"
                or type(SC.BaseLife.snapshotResident) ~= "function" then
                return false, "group_prevalidation:resident_duty_unavailable", results
            end
            if type(SC.BaseLife.restoreResident) ~= "function" then
                return false, "group_prevalidation:resident_restore_unavailable", results
            end
            local resident = type(SC.BaseLife.resident) == "function"
                and SC.BaseLife.resident(plan.id) or nil
            plan.residentPresent = resident ~= nil
            if resident and resident.role == "chef" then
                if not SC.ChefWork or type(SC.ChefWork.canLeaveDuty) ~= "function" then
                    return false, "group_prevalidation:chef_work_unavailable", results
                end
                local called, allowed, reason = pcall(SC.ChefWork.canLeaveDuty,
                    plan.id)
                if not called or allowed ~= true then
                    return false, "group_prevalidation:"
                        .. tostring(called and reason or allowed), results
                end
            end
            local snapshot, snapshotReason = SC.BaseLife.snapshotResident(plan.id)
            if snapshot == nil then
                return false, "group_prevalidation:" .. tostring(snapshotReason), results
            end
            plan.residentSnapshot = snapshot
        end
        if (plan.baseAssignment or (plan.releaseDuty and plan.residentPresent))
            and type(SC.BaseLife.canChangeResidentJobs) == "function" then
            local assignment = plan.baseAssignment
            local called, allowed, reason = pcall(SC.BaseLife.canChangeResidentJobs, plan.id,
                assignment and assignment.role, assignment ~= nil and assignment.duty == true)
            if not called or allowed ~= true then
                local failure = called and reason or allowed
                results[index].ok, results[index].reason = false, failure
                return false, "group_prevalidation:" .. tostring(failure), results
            end
        end
    end

    local function rollbackAll()
        local complete = true
        for index, rollback in ipairs(plans) do
            states[rollback.actor] = rollback.before
            restoreStorage(rollback.actor, rollback.entry, rollback.storage)
            if rollback.residentSnapshot then
                local restored, reason = restoreResidentForOrder(
                    "squad-rollback-resident", rollback.id, rollback.residentSnapshot)
                if not restored then
                    results[index].rollbackIncomplete = true
                    results[index].rollbackReason = reason
                    complete = false
                end
            end
        end
        return complete
    end

    local function rollbackFailure(index, cause, reason)
        local complete = rollbackAll()
        results[index].ok = false
        results[index].reason = reason
        local prefix = complete and "group_rollback:" or "group_rollback_incomplete:"
        return false, prefix .. cause, results
    end

    -- Persist the staged states. A failure restores every member's exact prior
    -- command state and stable storage, including the member that failed.
    if not addon then
        for _, plan in ipairs(plans) do
            local released, releaseReason = preemptDrivingForOrder(plan.actor, command)
            if not released then return false, "group_prevalidation:" .. releaseReason, results end
        end
    end
    for index, plan in ipairs(plans) do
        local persisted, persistenceError = pcall(writeStable, plan.actor, plan.entry, plan.staged)
        if not persisted then
            return rollbackFailure(index, "persistence_failed", persistenceError)
        end
        states[plan.actor] = plan.staged
    end
    -- Resident role/duty is part of the same logical command.  Apply it only
    -- after every command state is durable, and restore both subsystems if an
    -- apply is rejected or throws.
    for index, plan in ipairs(plans) do
        if plan.baseAssignment or (plan.releaseDuty and plan.residentPresent) then
            local called, applied, assignmentReason
            if plan.baseAssignment then
                called, applied, assignmentReason = pcall(
                    SC.BaseLife.applyResidentAssignment, plan.baseAssignment)
            else
                called, applied, assignmentReason = pcall(
                    SC.BaseLife.setDuty, plan.id, false)
            end
            if not called or applied ~= true then
                return rollbackFailure(index, "resident_assignment_failed",
                    called and assignmentReason or applied)
            end
        end
    end
    for _, plan in ipairs(plans) do
        temporaryStaySuperseded(plan.actor, plan.staged)
    end
    -- BaseLife and command state now agree. Clear each old base action after
    -- the duty release has been accepted by its owner.
    if SC.BaseWork and type(SC.BaseWork.cancel) == "function" then
        for index, plan in ipairs(plans) do
            if plan.releaseDuty then
                local called, cancelled, reason = pcall(SC.BaseWork.cancel,
                    plan.actor, "left_base_duty")
                if not called or cancelled ~= true then
                    return rollbackFailure(index, "base_work_cancel_failed",
                        called and reason or cancelled)
                end
            end
        end
    end
    if SC.Downtime and type(SC.Downtime.cancel) == "function" then
        for _, plan in ipairs(plans) do
            SC.Call.checkedUnless("commands", "squad-command-downtime", false,
                SC.Downtime.cancel, plan.actor, "command")
        end
    end
    if SC.Positioning and type(SC.Positioning.cancelConversation) == "function" then
        for _, plan in ipairs(plans) do
            SC.Call.checked("commands", "squad-command-conversation", SC.Positioning.cancelConversation,
                plan.actor, "conversation_interrupted_by_order")
        end
    end
    if SC.Decision and type(SC.Decision.cancelWork) == "function" then
        for _, plan in ipairs(plans) do
            SC.Call.checked("commands", "squad-command-work",
                SC.Decision.cancelWork, plan.actor, "group_command")
        end
    end
    if command == "set_ride_with_player" and SC.Vehicle
        and type(SC.Vehicle.invalidateManifests) == "function" then
        SC.Vehicle.invalidateManifests()
    end
    if command == "set_weapon_priority" and SC.Combat then
        -- Equip only after every member has committed; a rejected group order
        -- must not clear manual choices or partially change held weapons.
        for _, plan in ipairs(plans) do
            if type(SC.Combat.clearManualWeapon) == "function" then
                SC.Call.checked("commands", "squad-manual-weapon", SC.Combat.clearManualWeapon, plan.actor)
            end
            if type(SC.Combat.equipPreferred) == "function" then
                pcall(SC.Combat.equipPreferred, plan.actor, plan.staged.weaponPriority)
            end
        end
    end
    if SC.Guidance and (command=="follow" or command=="stay" or command=="retreat"
        or command=="regroup" or command=="guard") then
        SC.Guidance.report("ordered")
    end
    if SC.Lifecycle and SC.Lifecycle.has("order.changed") then
        for _, plan in ipairs(plans) do
            publishOrderChange(plan.id, plan.before.order, plan.before.commandSerial, plan.staged)
        end
    end
    return true, "issued", results
end

local function issueGroupAtomic(group, command, payload, player)
    if type(group) ~= "string" or group == "" then return false, "invalid_group", {} end
    local members = groupMembers(group)
    if #members == 0 then return false, "no_group_members", {} end
    return issueMemberSetAtomic(members, command, payload, player)
end

local function issueTeamDoctrine(payload, player)
    local cleanPayload = groupPayload(payload)
    local doctrine = type(cleanPayload) == "table"
        and (cleanPayload.doctrine or cleanPayload.mode) or cleanPayload
    if not combatDoctrines[doctrine] then return false, "invalid_combat_doctrine", {} end
    if type(rawModData(player)) ~= "table" then
        return false, "player_mod_data_unavailable", {}
    end
    local members = teamMembers()
    local accepted, reason, results = issueMemberSetAtomic(
        members, "set_combat_doctrine", cleanPayload, player)
    if not accepted then return false, reason, results end
    local stored, storeReason = storeTeamDoctrine(player, doctrine)
    if not stored then return false, storeReason, results end
    if SC.Combat and type(SC.Combat.equipPreferred) == "function" then
        for _, member in ipairs(members) do
            pcall(SC.Combat.equipPreferred, member.actor,
                member.state and member.state.weaponPriority or "best")
        end
    end
    return true, doctrine, results
end

local function issueTeamFollowFanOut(payload, player)
    local enabled = type(payload) == "table" and payload.enabled
    if type(enabled) ~= "boolean" then return false, "invalid_boolean", {} end
    local data = rawModData(player)
    if type(data) ~= "table" then
        return false, "player_mod_data_unavailable", {}
    end
    data.SC_TeamFollowFanOut = enabled
    return true, enabled and "fan_out" or "follow_column", {}
end

local function issueGroupVehicle(group, command, payload, player)
    if type(group) ~= "string" or group == "" then return false, "invalid_group", {} end
    if command ~= "board_vehicle" and command ~= "exit_vehicle" then
        return false, "unsupported_group_vehicle_command", {}
    end
    local cleanPayload = groupPayload(payload)
    local vehicle
    if type(cleanPayload) == "table" then vehicle = cleanPayload.vehicle else vehicle = cleanPayload end
    if command == "board_vehicle" and not vehicle and player then
        vehicle = select(1, U().call(player, "getVehicle"))
    end
    if command == "board_vehicle" and not vehicle then return false, "vehicle_unavailable", {} end
    local actorService = SC.Actor
    if type(actorService) ~= "table" or type(actorService.setMovement) ~= "function" then
        return false, "actor_executor_unavailable", {}
    end
    local members = groupMembers(group)
    if #members == 0 then return false, "no_group_members", {} end

    -- Fix and validate the complete member set before starting any native
    -- action. Vehicle entry/exit is not rollback-safe after an executor accepts
    -- it, so the result explicitly reports partial non-rollback completion.
    if blockedMember(members, command) then return false, "cannot_walk", {} end
    local plans = {}
    for _, member in ipairs(members) do
        local actor, entry, reason = resolve(member.id)
        if not actor then return false, reason, {} end
        if SC.BaseWatch and SC.BaseWatch.isRemoteResident
            and SC.BaseWatch.isRemoteResident(actor, player) then
            return false, "group_prevalidation:base_watch_radio_required", {}
        end
        if SC.Expedition and SC.Expedition.isMember(actor) then
            return false, "group_prevalidation:expedition_leader_radio_required", {}
        end
        local memberVehicle = vehicle
        if command == "exit_vehicle" then
            memberVehicle = select(1, U().call(actor, "getVehicle"))
            if not memberVehicle then return false, "member_not_in_vehicle:" .. tostring(member.id), {} end
        end
        plans[#plans + 1] = {
            actor = actor,
            entry = entry,
            id = member.id,
            vehicle = memberVehicle,
        }
    end

    local results = {}
    for index, plan in ipairs(plans) do
        local memberPayload = type(cleanPayload) == "table" and U().copyShallow(cleanPayload) or {}
        memberPayload.vehicle = plan.vehicle
        local accepted, reason = issueOne(plan.id, command, memberPayload, player)
        results[#results + 1] = {
            id = plan.id,
            ok = accepted == true,
            reason = reason,
            rollback = false,
        }
        if not accepted then
            return false, index > 1 and "group_partial_nonrollback" or "group_rejected", results
        end
    end
    return true, "issued_nonrollback", results
end

function Commands.issue(companionId, command, payload, player)
    if SC.OrderRegistry.addonOrderCallbackBusy and SC.OrderRegistry.addonOrderCallbackBusy() then return false, "addon_callback_busy" end
    if type(payload) == "table" and payload.scope == "team" then
        if command == "stop_field_work" and SC.FieldWork then
            return SC.FieldWork.stop("stopped_by_player")
        elseif command == "resume_field_work" and SC.FieldWork then
            return SC.FieldWork.resume()
        end
        if command == "set_combat_doctrine" then
            return issueTeamDoctrine(payload, player)
        elseif command == "set_follow_fan_out" then
            return issueTeamFollowFanOut(payload, player)
        end
        return false, "unsupported_team_command", {}
    end
    if type(payload) == "table" and payload.scope == "group" then
        if OrderContract.group(command) == "vehicle" then
            return issueGroupVehicle(payload.group, command, payload, player)
        end
        return issueGroupAtomic(payload.group, command, payload, player)
    end
    return issueOne(companionId, command, payload, player)
end

-- Only an exact pending departure may defer the public left notification.
function Commands.dismissForDeparture(id, player)
    local entry = SC.Registry.byId(id)
    if not entry or not SC.CompanionLife or not SC.CompanionLife.ownsDeparture(entry) then
        return false, "companion_unavailable"
    end
    return issueOne(id, "dismiss", nil, player, true, true)
end

function Commands.pendingBaseOrder(actor)
    local request = pendingBaseOrders[actor]
    if not request then return false end
    return true, request.command, request.reason
end

-- An add-on order or move refuses a camp worker who cannot stop yet. Drop the
-- retry that refusal queued, so the command never lands later on its own.
function Commands.dropPendingOrder(actor, command)
    local request = actor and pendingBaseOrders[actor]
    if request and request.command == command then pendingBaseOrders[actor] = nil end
end

local function reportBaseOrder(actor, request, accepted, reason)
    if not accepted and reason ~= "base_order_superseded"
        and SC.Diagnostics and type(SC.Diagnostics.report) == "function" then
        local detail = type(reason) == "string" and string.match(reason, "^[%w_]+$")
            and reason or "base_work_cancel_failed"
        SC.Diagnostics.report("order-handback", request.id, request.command .. " blocked: " .. detail)
    end
    local shown = false
    if SC.UI and type(SC.UI.reportOrderResult) == "function" then
        local okay, value = pcall(SC.UI.reportOrderResult,
            request.id, request.command, accepted, reason)
        shown = okay and value == true
    end
    if not shown and request.player then
        local feedback = SC.ActionFeedback and SC.ActionFeedback.reason(reason)
        local message = accepted and U().text("UI_SC_CommandAcceptedDetail",
            "Order sent: %1", request.command)
            or U().text("UI_SC_CommandRejectedDetail", "Could not send: %1", request.command)
        if not accepted and feedback then message = message .. ": " .. feedback.cause end
        U().call(request.player, "setHaloNote", message)
    end
end

function Commands.updatePendingOrder(actor, player, current)
    local request = pendingBaseOrders[actor]
    if not request then return false end
    if blocksOrder(actor, request.command) then
        pendingBaseOrders[actor] = nil
        reportBaseOrder(actor, request, false, "cannot_walk")
        return false, "cannot_walk"
    end
    current = tonumber(current) or U().nowMs()
    local state = states[actor]
    if not state or U().isDead(actor) or state.order ~= "base_duty"
        or state.commandSerial ~= request.serial
        or request.player and U().isDead(request.player) then
        pendingBaseOrders[actor] = nil
        reportBaseOrder(actor, request, false, "base_order_superseded")
        return false, "base_order_superseded"
    end
    if current < request.nextAt then return true, "base_order_pending" end
    if current <= request.deadline then
        request.nextAt = current + 500
        local accepted, reason = issueOne(request.id, request.command,
            request.payload, request.player or player, true)
        if accepted then
            pendingBaseOrders[actor] = nil
            reportBaseOrder(actor, request, true, reason)
            return true, reason
        end
        request.reason = reason
        if reason == "base_watch_leader_on_duty" or incompleteDutyRollback(reason) then
            request.deadline = current
        end
    end
    if current >= request.deadline then
        pendingBaseOrders[actor] = nil
        reportBaseOrder(actor, request, false, request.reason or "base_work_cancel_failed")
        return false, request.reason
    end
    return true, "base_order_pending"
end

function Commands.teamCombatDoctrine(player)
    return teamDoctrineForPlayer(player)
end

function Commands.teamFollowFanOut(player)
    return teamFollowFanOutForPlayer(player)
end

function Commands.conversation(companionId, action, player)
    if not conversationActions[action] and not OrderContract.inConversation(action) then
        return false, "unsupported_conversation"
    end
    return Commands.issue(companionId, action, nil, player)
end

-- A camp barricade is handed to an ordinary work order. Deleting only the
-- queue row leaves that order (and its native action) executable. Retire every
-- loaded order bound to this exact job, including a former lease holder.
function Commands.cancelBaseJob(jobId, reason)
    if type(jobId) ~= "string" then return false, "invalid_base_job" end
    for _, actor in ipairs(SC.Registry and SC.Registry.living() or {}) do
        local state = states[actor]
        local data = rawModData(actor)
        if not state and type(data) == "table" and data.SC_WorkBaseJobId == jobId then
            local _, entry = U().resolveActor(U().idOf(actor))
            state = snapshotState(actor, entry)
        end
        local ownsOrder = state and state.order == "work"
            and type(state.workTarget) == "table" and state.workTarget.baseJobId == jobId
        local native = SC.NativeActions
        local ownsAction = native and type(native.workJobId) == "function"
            and native.workJobId(actor) == jobId
        if ownsOrder or ownsAction then
            local stopped, why
            if ownsOrder and SC.Decision and type(SC.Decision.cancelWork) == "function" then
                stopped, why = SC.Decision.cancelWork(actor, reason or "base_job_cancelled")
            elseif native and type(native.cancelWork) == "function" then
                stopped, why = native.cancelWork(actor, reason or "base_job_cancelled")
            end
            if stopped ~= true then return false, why or "barricade_cancel_pending" end
            if ownsOrder then
                if SC.Encounter and type(SC.Encounter.cancelPlayerSupply) == "function" then
                    SC.Encounter.cancelPlayerSupply(actor)
                end
                if SC.Navigation and type(SC.Navigation.cancel) == "function" then
                    SC.Navigation.cancel(actor, reason or "base_job_cancelled")
                end
                if U().stop(actor) ~= true then return false, "barricade_stop_pending" end
                local nextOrder = state.returnOrder
                if nextOrder ~= "follow" and nextOrder ~= "stay" and nextOrder ~= "guard"
                    and nextOrder ~= "base_duty" then nextOrder = "stay" end
                local previousOrder, previousSerial = state.order, state.commandSerial
                state.order = nextOrder
                clearWorkState(state)
                state.tacticalTarget, state.pendingInteraction = nil, nil
                if nextOrder == "stay" and not state.anchor then state.anchor = positionTable(actor) end
                if nextOrder == "follow" then state.anchor = nil end
                local id = U().idOf(actor)
                local _, entry = U().resolveActor(id)
                states[actor] = state
                markCommand(actor, entry, state)
                publishOrderChange(id, previousOrder, previousSerial, state)
            end
        end
    end
    return true, "base_work_cancelled"
end

function Commands.issueGroup(group, command, payload, player)
    if SC.OrderRegistry.addonOrderCallbackBusy and SC.OrderRegistry.addonOrderCallbackBusy() then
        return false, "addon_callback_busy", {}
    end
    return issueGroupAtomic(group, command, payload, player)
end

-- Once the camp is abandoned, a loaded companion still on base duty stays
-- where it stands instead of working for a camp that no longer exists. Stay
-- releases its resident duty and any in-flight base action on the way.
function Commands.leaveAbandonedBase(player)
    if SC.BaseLife and type(SC.BaseLife.active) == "function"
        and SC.BaseLife.active() ~= nil then
        return 0, "base_still_active"
    end
    local released = 0
    for _, actor in ipairs(SC.Registry and SC.Registry.living() or {}) do
        local state = Commands.peek(actor)
        local id = U().idOf(actor)
        if type(state) == "table" and state.order == "base_duty" and id ~= nil
            and Commands.issue(id, "stay", nil, player) == true then
            released = released + 1
        end
    end
    return released, "released_base_duty"
end

function Commands.whistle(player)
    if not player or U().isDead(player) then return false, "invalid_player" end
    local x, y, z = U().position(player)
    if type(addSound) == "function" then pcall(addSound, player, x, y, z, 24, 35) end
    if SC.Senses and type(SC.Senses.hear) == "function" then
        SC.Senses.hear(player, x, y, z, 24, 35, "whistle")
    end
    local results, count = {}, 0
    for _, actor in ipairs(U().registryLiving(U().config("maxCompanions"))) do
        local state = states[actor] or snapshotState(actor)
        if state.recruited and (state.order == "follow" or state.order == "regroup") then
            local id = U().idOf(actor)
            local ok, reason = Commands.issue(id, "regroup", nil, player)
            results[#results + 1] = { id = id, ok = ok, reason = reason }
            if ok then count = count + 1 end
        end
    end
    return true, "whistle", count, results
end

local handSigns = {
    follow = { emote = "followme", command = "follow" },
    hold = { emote = "freeze", command = "stay" },
    regroup = { emote = "comehere", command = "regroup" },
    cautious = { emote = "followbehind", command = "cautious_follow" },
    move_out = { emote = "moveout", command = "follow" },
    cease_fire = { emote = "ceasefire", command = "hold_fire" },
    fire = { emote = "signalfire", command = "fire_at_will" },
    fall_back = { emote = "comefront", command = "retreat" },
}

function Commands.isHandSign(sign)
    return type(sign) == "string" and handSigns[sign] ~= nil
end

function Commands.handSign(player, sign)
    local specification = handSigns[sign]
    if not player or not specification or U().isDead(player) then return false, "invalid_signal" end
    local _, playerEmoteOk = U().call(player, "playEmote", specification.emote)
    if not playerEmoteOk then return false, "player_emote_unavailable" end
    local results, count = {}, 0
    for _, actor in ipairs(U().registryLiving(U().config("maxCompanions"))) do
        local state = states[actor] or snapshotState(actor)
        if state.recruited and U().canSee(actor, player) then
            local id = U().idOf(actor)
            local ok, reason = Commands.issue(id, specification.command, nil, player)
            results[#results + 1] = { id = id, ok = ok, reason = reason }
            if ok then
                count = count + 1
                if SC.Relationship and type(SC.Relationship.playEmote) == "function" then
                    pcall(SC.Relationship.playEmote, actor, "signalok")
                end
            end
        end
    end
    return true, sign, count, results
end

function Commands.peek(actor)
    if not actor then return nil end
    return states[actor] or stateFor(actor)
end

-- UI discovery may inspect an initialized actor without creating command
-- state, restoring storage, or refreshing player attack protection.
function Commands.peekExisting(actor)
    return actor and states[actor] or nil
end

-- Spawn initialization runs before registration, so its factory-created cache
-- cannot represent a player order. Once registered, a newer revision wins.
function Commands.restoreCommandSerial(actor, serial)
    if type(serial) ~= "number" or serial ~= math.floor(serial) or serial < 0 or serial > 10000000 then
        return false,"invalid_saved_command_serial"
    end
    local state = states[actor]
    local data = rawModData(actor)
    if type(data) ~= "table" then return false,"command_moddata_unavailable" end
    local id = SC.Registry and SC.Registry.idOf and SC.Registry.idOf(actor)
    local record = id and SC.Registry.byId(id)
    local current = state and tonumber(state.commandSerial) or tonumber(data.SC_CommandSerial) or 0
    if record and record.actor == actor and current ~= 0 and current ~= serial then
        return false,"restored_command_serial_conflict"
    end
    data.SC_CommandSerial = serial
    if state then state.commandSerial = serial end
    return true
end

-- Only ordinary travel can be replaced by an injury. A worker, treatment,
-- ladder or temporary owner must finish through its own handoff first.
function Commands.postPatient(actor, entry)
    if not entry or entry.actor ~= actor or not entry.rescueLeg
        or SC.Registry.byId(entry.id) ~= entry or not SC.Registry.isActive(actor, entry.id)
        or temporaryStays[actor] or pendingBaseOrders[actor]
        or SC.ActionSupervisor and SC.ActionSupervisor.peekOwner(actor) == "rescue" then
        return false
    end
    local resident = entry.recruited == false
    if resident and (not SC.FolkRescue or not SC.FolkRescue.patient(entry, actor)) then return false end
    local state = stateFor(actor, entry)
    local order = state.order
    if state.recruited ~= entry.recruited or state.expeditionMember or state.followCarSqlId
        or state.workTarget then return false end
    if resident then
        if order ~= "faction_duty" or state.factionId ~= entry.factionId
            or state.factionRole ~= entry.factionRole or state.addonIntent or state.returnOrder then return false end
    elseif entry.recruited ~= true or state.factionId or entry.factionId
        or order ~= "follow" and order ~= "regroup" and order ~= "stay"
            and order ~= "guard" and order ~= "move_to" then return false end
    local square = actor:getCurrentSquare()
    local x, y, z = actor:getX(), actor:getY(), actor:getZ()
    if not square or not square:TreatAsSolidFloor() or math.floor(x) ~= square:getX()
        or math.floor(y) ~= square:getY() or z ~= square:getZ() then return false end
    local staged = copyCommandState(state)
    if not staged then return false end
    if not resident then clearWorkState(staged) end
    staged.order = resident and "faction_duty" or "stay"
    staged.anchor = { x = x, y = y, z = z, square = square }
    staged.guardSide, staged.tacticalTarget, staged.pendingInteraction = nil, nil, nil
    staged.commandSerial = (state.commandSerial or 0) + 1
    staged.lastCommandAt = U().nowMs()
    if SC.Actor.stop(actor) ~= true or actor:isMoving() ~= false
        or U().call(actor, "hasPendingMovement") == true then return false end
    if SC.Navigation and SC.Navigation.peek(actor) then
        local cancelled, why = SC.Navigation.cancel(actor, "cannot_walk")
        if not cancelled or why == "ladder_finishing" then return false end
    end
    if resident and (states[actor] ~= state or not SC.FolkRescue.patient(entry, actor)
        or entry.factionId ~= staged.factionId or entry.factionRole ~= staged.factionRole
        or x ~= actor:getX() or y ~= actor:getY() or z ~= actor:getZ()) then return false end
    return commitDetached(actor, entry, staged)
end

-- Changing membership cannot release a live pair or relocate a resting patient.
function Commands.patientAtRest(actor, entry)
    if not entry or entry.actor ~= actor or not entry.rescueLeg
        or SC.Registry.byId(entry.id) ~= entry or not SC.Registry.isActive(actor, entry.id)
        or temporaryStays[actor] or pendingBaseOrders[actor]
        or not SC.ActionSupervisor or SC.ActionSupervisor.peekOwner(actor)
        or not SC.Rescue or not SC.Rescue.atRest or not SC.Rescue.atRest(actor)
        or SC.Actor.pendingPatientPost(actor) or actor:getVehicle()
        or actor:isMoving() or U().call(actor, "hasPendingMovement") == true
        or SC.Navigation and SC.Navigation.peek(actor) then return false end
    local current = states[actor] or snapshotState(actor, entry)
    return current.recruited == entry.recruited and current.factionId == entry.factionId
        and current.factionRole == entry.factionRole
        and current.order == (current.recruited and "stay" or "faction_duty")
        and current.anchor ~= nil and current.anchor.x == actor:getX()
        and current.anchor.y == actor:getY() and current.anchor.z == actor:getZ()
end

-- Expedition arrival replaces the suspended order without consuming a player
-- command serial. The delivery receipt still owns any authorized restocking.
function Commands.stayAtExpeditionCamp(actor, expectedSerial)
    local state = Commands.peek(actor)
    if not state then return false, "companion_unavailable" end
    if tonumber(state.commandSerial) ~= tonumber(expectedSerial) then
        return true, "new_player_order"
    end
    local anchor = positionTable(actor)
    if not anchor then return false, "camp_arrival_position_unavailable" end
    if state.order == "stay" and sameAnchor(state.anchor, anchor) then
        return true, "stay"
    end
    local _, entry = U().resolveActor(U().idOf(actor))
    return setOrder(actor, entry, state, "stay", anchor, nil, true)
end

-- Homecoming may restore an existing base role after essential restocking.
-- A real player command increments this serial, so it always wins the race.
function Commands.resumeBaseDutyIfUnchanged(companionId, expectedSerial, baseId)
    local record = SC.Registry and SC.Registry.byId(companionId)
    local actor = record and record.actor
    if not actor or U().isDead(actor) then return false, "companion_unavailable" end
    if blocksOrder(actor, "base_duty") then return false, "cannot_walk" end
    local base = SC.BaseLife and SC.BaseLife.active()
    if not base or base.id ~= baseId then return false, "base_changed" end
    local state = states[actor] or stateFor(actor)
    if tonumber(state.commandSerial) ~= tonumber(expectedSerial) then
        return false, "new_player_order"
    end
    if state.order == "base_duty" then return true, "already_on_base_duty" end
    local _, entry = U().resolveActor(companionId)
    local previousOrder, previousSerial = state.order, state.commandSerial
    local assigned, reason = enterBaseDuty(actor, entry, state)
    if assigned then publishOrderChange(companionId, previousOrder, previousSerial, state) end
    return assigned, reason
end

-- The convoy gives up a follow car that cannot work. That is not a new player
-- order: keep the companion's current activity and drop only the assignment.
function Commands.releaseFollowCar(actor, reason)
    if not actor then return false, "actor_missing" end
    local state = states[actor] or stateFor(actor)
    if type(state) ~= "table" or state.followCarSqlId == nil then
        return false, "no_follow_car"
    end
    state.followCarSqlId = nil
    local _, entry = U().resolveActor(U().idOf(actor))
    writeStable(actor, entry, state)
    if SC.Vehicle and type(SC.Vehicle.invalidateManifests) == "function" then
        SC.Vehicle.invalidateManifests()
    end
    return true, reason or "follow_car_released"
end

-- A base restriction can change independently of a player command. Refresh its
-- native hit marker immediately when a companion is exiled or welcomed back.
function Commands.refreshPlayerAttackProtection(actor)
    if not actor then return false end
    return syncPlayerAttackProtection(actor, states[actor] or stateFor(actor))
end

-- An exiled survivor still holds whatever order it was given -- releasing the
-- crisis hands that order straight back -- but must not act on it. Reading the
-- untouched Follow order was enough to walk a supposedly exiled companion back
-- into camp as soon as its departure route finished.
local function exiledFromCamp(actor)
    if not SC.BaseLife or type(SC.BaseLife.restriction) ~= "function" then return false end
    local id = U().idOf(actor)
    if id == nil then return false end
    local ok, restriction = pcall(SC.BaseLife.restriction, id)
    return ok and restriction == "exiled"
end

-- Return the command view used by the decision loop. The stable state itself is
-- never mutated: only the effective order becomes Stay while inventory is open
-- or while the camp has exiled this survivor.
function Commands.effective(actor)
    local state = Commands.peek(actor)
    if type(state) ~= "table" then return state end
    local temporary = temporaryStays[actor]
    local exiled = exiledFromCamp(actor)
    if not temporary and not exiled then return state end
    local copy = U().copyShallow(state)
    copy.order = "stay"
    copy.anchor = temporary and temporary.anchor or nil
    copy.scavenge = false
    copy.tacticalTarget = nil
    copy.pendingInteraction = nil
    if temporary then copy.temporaryStay = true end
    if exiled then copy.exiled = true end
    return copy
end

local function stopForTemporaryStay(actor, opening)
    if opening then
        if SC.Downtime and type(SC.Downtime.cancel) == "function" then
            SC.Call.checkedUnless("commands", "inventory-downtime", false,
                SC.Downtime.cancel, actor, "inventory_opened")
        end
        if SC.Decision and type(SC.Decision.cancelWork) == "function" then
            SC.Call.checked("commands", "inventory-work", SC.Decision.cancelWork, actor, "inventory_opened")
        end
        if SC.Encounter and type(SC.Encounter.cancelScavenge) == "function" then
            SC.Call.checked("commands", "inventory-scavenge",
                SC.Encounter.cancelScavenge, actor, "inventory_opened")
        end
        if SC.Logistics and type(SC.Logistics.reset) == "function" then
            pcall(SC.Logistics.reset, actor)
        end
        if SC.BaseWork and type(SC.BaseWork.cancel) == "function" then
            SC.Call.checked("commands", "inventory-base-work",
                SC.BaseWork.cancel, actor, "inventory_opened")
        end
        if SC.Autonomy and type(SC.Autonomy.interrupt) == "function" then
            pcall(SC.Autonomy.interrupt, actor, "inventory_opened")
        end
    end
    if SC.Navigation and type(SC.Navigation.cancel) == "function" then
        SC.Call.checkedUnless("commands", "inventory-path", false,
            SC.Navigation.cancel, actor, opening and "inventory_opened" or "inventory_closed")
    end
    U().stop(actor)
end

function Commands.beginTemporaryStay(actor, reason)
    if not actor or not U().isValidActor(actor) then return nil, "invalid_actor" end
    local existing = temporaryStays[actor]
    if existing then return existing, "already_held" end
    local state = Commands.peek(actor)
    if type(state) ~= "table" then return nil, "command_state_unavailable" end
    temporaryStaySerial = temporaryStaySerial + 1
    local token = {
        actor = actor,
        serial = temporaryStaySerial,
        reason = reason or "temporary_stay",
        originalOrder = state.order,
        originalAnchor = state.anchor,
        anchor = positionTable(actor),
    }
    temporaryStays[actor] = token
    stopForTemporaryStay(actor, true)
    return token, "temporary_stay"
end

function Commands.endTemporaryStay(actor, token)
    actor = actor or (type(token) == "table" and token.actor or nil)
    if not actor then return false, "invalid_actor" end
    local current = temporaryStays[actor]
    if current == nil then return true, "superseded_by_command" end
    if token ~= nil and token ~= current then return false, "temporary_stay_token_mismatch" end
    temporaryStays[actor] = nil
    stopForTemporaryStay(actor, false)
    return true, "temporary_stay_released"
end

function Commands.isTemporaryStay(actor)
    return actor ~= nil and temporaryStays[actor] ~= nil
end

function Commands.persist(actor)
    if not actor then return false, "invalid_actor" end
    local state = states[actor] or stateFor(actor)
    local _, entry = U().resolveActor(U().idOf(actor))
    local storage = snapshotStorage(actor, entry)
    local ok, reason = pcall(writeStable, actor, entry, state)
    if not ok then restoreStorage(actor, entry, storage) end
    return ok == true, ok and "state_persisted" or reason
end

local function relationshipMilestone(actor, beforeScore, beforeTier, state, player)
    local relationship = SC.Relationship
    local tier = relationship.tier(state)
    if tier == beforeTier or relationship.score(state) <= beforeScore then return end
    local stage = U().text("UI_SC_State_" .. tier, tier)
    local name = U().nameOf(actor)
    local message = U().text("UI_SC_Social_milestone",
        name .. ": relationship is now " .. stage .. ".", name, stage)
    if SC.Interaction then pcall(SC.Interaction.note, U().idOf(actor), "system", message) end
    if player then U().call(player, "setHaloNote", message) end
end

-- Called only after the transfer journal verifies the exact item in this
-- recipient's inventory. Persist a staged copy so failed writes can roll back.
function Commands.recordHelp(actor, kind, item, relief)
    local id = actor and U().idOf(actor)
    if not id then return false, "invalid_actor" end
    local resolved, entry = U().resolveActor(id)
    if resolved ~= actor or not actor then return false, "invalid_actor" end
    local inventory = select(1, U().call(actor, "getInventory"))
    if not inventory or not U().inventoryContains(inventory, item) then
        return false, "help_transfer_unverified"
    end
    local prior = stateFor(actor, entry)
    local staged, reason = copyCommandState(prior)
    if not staged then return false, reason end
    local beforeScore, beforeTier = SC.Relationship.score(staged), SC.Relationship.tier(staged)
    local accepted, result = SC.Relationship.noteHelp(staged, kind, relief)
    if not accepted then return false, result end
    local storage = snapshotStorage(actor, entry)
    local saved, failure = pcall(writeStable, actor, entry, staged)
    if not saved then restoreStorage(actor, entry, storage); return false, failure end
    states[actor] = staged
    pcall(relationshipMilestone, actor, beforeScore, beforeTier, staged)
    Commands.reportRelationship(actor, prior.trust, prior.bond)
    return true, result
end

-- relationship.changed reports a recruited companion's new trust and bond
-- once the change is the live, saved command state. Nothing changed, nobody
-- listening, or someone not recruited: no event.
function Commands.reportRelationship(actor, trust, bond)
    local state = actor and states[actor]
    if type(state) ~= "table" or state.recruited ~= true or state.trust == trust and state.bond == bond
        or not SC.Lifecycle or not SC.Lifecycle.has("relationship.changed") then return end
    local id = U().idOf(actor)
    if type(id) ~= "string" or not SC.Registry.byId(id) then return end
    SC.Lifecycle.publishRelationship(id, state.trust, state.bond, SC.Relationship.tier(state))
end

-- Writes to a live command state report through here. A staged copy is not
-- in states yet; the commit that makes it live reports it instead.
function Commands.relationshipWritten(state, trust, bond)
    if type(state) ~= "table" or state.trust == trust and state.bond == bond
        or not SC.Lifecycle or not SC.Lifecycle.has("relationship.changed") then return end
    for actor, current in pairs(states) do
        if current == state then
            if relationshipHeld[actor] then return end
            return Commands.reportRelationship(actor, trust, bond)
        end
    end
end

-- Add-on trust and bond changes (lf.companions.adjust). Commits a staged copy
-- and returns the measured change with a receipt: the caller undoes it if the
-- rest of its request fails, or finishes it, which adds the stock milestone
-- note and the event.
function Commands.adjustRelationship(actor, trust, bond)
    local id = actor and U().idOf(actor)
    if not id then return nil, "invalid_actor" end
    local resolved, entry = U().resolveActor(id)
    if resolved ~= actor then return nil, "invalid_actor" end
    local current = states[actor] or stateFor(actor, entry)
    local staged, reason = copyCommandState(current)
    if not staged then return nil, reason end
    local measured = SC.Relationship.shift(staged, trust, bond)
    local storage = snapshotStorage(actor, entry)
    local saved, failure = pcall(writeStable, actor, entry, staged)
    if not saved then restoreStorage(actor, entry, storage); return nil, failure end
    states[actor] = staged
    return measured, { actor = actor, entry = entry, prior = current, staged = staged, storage = storage,
        score = SC.Relationship.score(current), tier = SC.Relationship.tier(current) }
end

function Commands.undoRelationship(receipt)
    if states[receipt.actor] ~= receipt.staged then return false end
    states[receipt.actor] = receipt.prior
    restoreStorage(receipt.actor, receipt.entry, receipt.storage)
    return true
end

function Commands.finishRelationship(receipt)
    pcall(relationshipMilestone, receipt.actor, receipt.score, receipt.tier, receipt.staged)
    Commands.reportRelationship(receipt.actor, receipt.prior.trust, receipt.prior.bond)
end

local function transitionFactionMembership(actor, specification, player)
    if actor == nil or type(specification) ~= "table" then
        return false, "invalid_faction_transition"
    end
    local id = U().idOf(actor)
    local resolved, entry, reason = resolve(id)
    if resolved == nil or resolved ~= actor then return false, reason or "unknown_companion" end
    local current = states[actor] or stateFor(actor, entry)
    if specification.expectedFactionId ~= nil
        and current.factionId ~= specification.expectedFactionId
        and (type(entry) ~= "table" or entry.factionId ~= specification.expectedFactionId) then
        return false, "faction_membership_changed"
    end
    if specification.expectedFactionRole ~= nil
        and current.factionRole ~= specification.expectedFactionRole
        and (type(entry) ~= "table" or entry.factionRole ~= specification.expectedFactionRole) then
        return false, "faction_role_changed"
    end
    if specification.expectedRecruited ~= nil
        and current.recruited ~= specification.expectedRecruited then
        return false, "recruitment_state_changed"
    end

    local patient = entry and entry.rescueLeg
    if patient and (not specification.phase or not SC.FolkRescue
        or not Commands.patientAtRest(actor, entry)
        or not SC.FolkRescue.transition(entry, actor, specification.origin, specification.phase)) then
        return false, "cannot_walk"
    end
    local driveReleased, driveReason = preemptDrivingForOrder(actor, "faction_membership")
    if not driveReleased then return false, driveReason end

    local before, beforeReason = copyCommandState(current)
    if not before then
        return false, "faction_transition_copy_failed:" .. tostring(beforeReason)
    end
    local storage = snapshotStorage(actor, entry)
    local staged, stagedReason = copyCommandState(current)
    if not staged then
        return false, "faction_transition_copy_failed:" .. tostring(stagedReason)
    end
    staged.recruited = specification.recruited == true
    staged.householdRefugee = specification.householdRefugee == true and true or nil
    staged.refugeeLeaveHour = staged.householdRefugee and specification.refugeeLeaveHour or nil
    if specification.formerBandit then
        staged.formerBandit = specification.formerBandit
    end
    local folk = specification.folk
    local identity = SC.FolkIdentity
    if folk and identity and identity.known(folk) then
        local existingFolk = staged.folk == folk or identity.canUpgrade(staged.folk, folk)
        if specification.clearFolk then
            if existingFolk then staged.folk, staged.folkFacts = nil, nil end
        elseif staged.folk == nil or existingFolk then
            staged.folk = folk
            staged.folkFacts = SC.FolkIdentity.savedFacts(folk, specification.folkFacts) or staged.folkFacts
        end
    end
    staged.factionId = type(specification.factionId) == "string"
        and specification.factionId or nil
    staged.factionRole = type(specification.factionRole) == "string"
        and specification.factionRole or nil
    if patient then
        staged.order = staged.recruited and "stay" or "faction_duty"
        staged.anchor = U().copyShallow(current.anchor)
    else
        staged.order = specification.order or (staged.recruited and "follow" or "faction_duty")
        staged.anchor = staged.order == "stay" and positionTable(actor) or nil
    end
    staged.tacticalTarget = nil
    staged.pendingInteraction = nil
    staged.workTarget = nil
    staged.returnOrder = nil
    staged.returnWorkMode = nil
    if staged.recruited then
        staged.rideWithPlayer = true
        -- Joining from a household starts with the team default; a trial
        -- member who completes keeps whatever the player has set since.
        if current.recruited ~= true then staged.scavenge = recruitScavengeDefault() end
        staged.workMode = workModes[staged.workMode] and staged.workMode or "auto"
        -- Somebody with their own way of fighting starts with it, and keeps
        -- what the player has set since.
        local own = identity and identity.doctrine and identity.doctrine(staged.folk)
        if not own then applyDoctrine(staged, teamDoctrineForPlayer(player))
        elseif current.recruited ~= true then applyDoctrine(staged, own) end
    else
        staged.group = nil
        staged.scavenge = false
        staged.allowOverload = false
        staged.rideWithPlayer = false
        staged.workMode = "build"
        applyDoctrine(staged, "close_defense")
    end
    staged.commandSerial = (tonumber(staged.commandSerial) or 0) + 1
    staged.lastCommandAt = U().nowMs()

    local persisted, persistenceError = pcall(writeStable, actor, entry, staged)
    if not persisted then
        states[actor] = before
        restoreStorage(actor, entry, storage)
        return false, "faction_transition_rollback:" .. tostring(persistenceError)
    end
    states[actor] = staged
    if SC.BaseLife and type(SC.BaseLife.setDuty) == "function" then
        pcall(SC.BaseLife.setDuty, id, false)
    end
    if SC.Downtime and type(SC.Downtime.cancel) == "function" then
        SC.Call.checkedUnless("commands", "faction-transition-downtime", false,
            SC.Downtime.cancel, actor, "faction_transition")
    end
    if SC.Decision and type(SC.Decision.cancelWork) == "function" then
        SC.Call.checked("commands", "faction-transition-work",
            SC.Decision.cancelWork, actor, "faction_transition")
    end
    if SC.Vehicle and type(SC.Vehicle.invalidateManifests) == "function" then
        SC.Vehicle.invalidateManifests()
    end
    return true, staged, patient and entry or nil
end

function Commands.releaseHouseholdRefugee(actor, factionId, role)
    if type(factionId) ~= "string" or type(role) ~= "string" then
        return false, "invalid_household_refugee"
    end
    local refugees = SC.HouseholdRefugee
    local leaveHour = refugees and refugees.arrivalLeaveHour() or nil
    if refugees and not leaveHour then return false, "household_refugee_time_unavailable" end
    local accepted, result = transitionFactionMembership(actor, {
        expectedFactionId = factionId,
        expectedFactionRole = role,
        expectedRecruited = false,
        recruited = false,
        householdRefugee = true,
        refugeeLeaveHour = leaveHour,
        order = "stay",
    })
    if not accepted then return false, result end
    return true, "household_refugee_arrived"
end

-- A refugee who waits at camp unasked leaves at this world hour. Sending
-- them away sets it to now; an older save's refugee gets its three days
-- from the first time it is seen. Persist a staged copy so a failed write
-- leaves the old hour in place.
function Commands.setRefugeeLeaveHour(actor, hour)
    if not refugeeHour(hour) then return false, "invalid_refugee_leave_hour" end
    local id = U().idOf(actor)
    local entry = id and SC.Registry and SC.Registry.byId(id)
    local current = entry and entry.actor == actor and stateFor(actor, entry)
    if not current or current.householdRefugee ~= true or current.recruited == true then
        return false, "not_a_household_refugee"
    end
    local staged, reason = copyCommandState(current)
    if not staged then return false, reason end
    staged.refugeeLeaveHour = hour
    local storage = snapshotStorage(actor, entry)
    local saved, saveReason = pcall(writeStable, actor, entry, staged)
    if not saved then
        restoreStorage(actor, entry, storage)
        return false, saveReason
    end
    states[actor] = staged
    return true, "refugee_leave_hour_set"
end

function Commands.releaseFactionCaptive(actor, factionId)
    if type(factionId) ~= "string" then return false, "invalid_captive_faction" end
    local accepted, result = transitionFactionMembership(actor, {
        expectedFactionId = factionId,
        expectedFactionRole = "captive",
        expectedRecruited = false,
        recruited = false,
        factionId = nil,
        factionRole = nil,
        -- Give the player time to speak to a freed survivor. They can be
        -- recruited through the ordinary neutral-survivor conversation.
        order = "stay",
    })
    if not accepted then return false, result end
    return true, "captive_released"
end

function Commands.releaseBanditPrisoner(actor, factionId, expectedRole, formerBandit)
    local acceptedFacts = SC.BanditCaptivity and SC.BanditCaptivity.savedFacts(formerBandit)
    if type(factionId) ~= "string" or type(expectedRole) ~= "string" or not acceptedFacts then
        return false, "invalid_bandit_prisoner"
    end
    local accepted, result = transitionFactionMembership(actor, {
        expectedFactionId = factionId, expectedFactionRole = expectedRole,
        expectedRecruited = false, recruited = false, order = "stay",
        formerBandit = acceptedFacts,
    })
    if not accepted then return false, result end
    return true, "bandit_prisoner_taken"
end

function Commands.releaseOddballMember(actor, factionId, expectedRole, order)
    if type(factionId) ~= "string" or type(expectedRole) ~= "string"
        or expectedRole == "leader" or expectedRole == "captive"
        or (order ~= "stay" and order ~= "wander") then
        return false, "invalid_oddball_release"
    end
    local accepted, result = transitionFactionMembership(actor, {
        expectedFactionId = factionId,
        expectedFactionRole = expectedRole,
        expectedRecruited = false,
        recruited = false,
        factionId = nil,
        factionRole = nil,
        order = order,
    })
    if not accepted then return false, result end
    return true, "oddball_member_released"
end

-- The bounded Strange Folk pulse calls this once for an exact older recruit.
-- Persist the same command serial and options as the previously saved actor.
function Commands.rememberFolk(actor, folk, folkFacts)
    local identity = SC.FolkIdentity
    if not identity then return false, "unknown_folk" end
    local known = identity.known(folk)
    local savedFacts = identity.savedFacts(folk, folkFacts)
    if not known and (not savedFacts or not savedFacts.voice) then return false, "unknown_folk" end
    local id = U().idOf(actor)
    local entry = id and SC.Registry and SC.Registry.byId(id)
    local current = entry and stateFor(actor, entry)
    if not current or current.recruited ~= true or current.factionId ~= nil then
        return false, "folk_actor_not_recruited"
    end
    -- A saved orphan trial can finish after its definition has gone. Only
    -- supplement the preference of the exact already-attributed companion.
    local savedVoice = current.folk == folk and savedFacts and savedFacts.voice
    local currentVoice = current.folkFacts and current.folkFacts.voice
    if savedVoice and savedVoice == currentVoice then return true end
    local supplementVoice = savedVoice and not currentVoice
    if not known and not supplementVoice then return false, "unknown_folk" end
    if not supplementVoice and current.folk ~= nil and not identity.canUpgrade(current.folk, folk) then
        return current.folk == folk
    end
    local staged, reason = copyCommandState(current)
    if not staged then return false, reason end
    staged.folk, staged.folkFacts = folk, savedFacts
    local storage = snapshotStorage(actor, entry)
    local saved, saveReason = pcall(writeStable, actor, entry, staged)
    if not saved then
        restoreStorage(actor, entry, storage)
        return false, saveReason
    end
    states[actor] = staged
    return true
end

function Commands.beginFactionTrial(actor, origin, player, repair)
    if type(origin) ~= "table" or type(origin.factionId) ~= "string"
        or type(origin.memberKey) ~= "string" then
        return false, "invalid_recruitment_origin"
    end
    local accepted, result, patient = transitionFactionMembership(actor, {
        origin = origin, phase = "begin",
        expectedFactionId = origin.factionId,
        expectedRecruited = false,
        recruited = true,
        folk = origin.folk,
        folkFacts = origin.folkFacts,
        factionId = nil,
        factionRole = nil,
        order = "follow",
    }, player)
    if not accepted then return false, result end
    if patient and repair == true then return true, "faction_trial_started" end
    if SC.Relationship and type(SC.Relationship.noteEvent) == "function" then
        SC.Relationship.noteEvent(result, "faction_trial_started", {
            trust = 2, bond = 1, morale = 1, counter = "factionTrialStarted",
        })
        Commands.persist(actor)
    end
    return true, "faction_trial_started"
end

-- An add-on's escort: its stranger follows the player as a companion on
-- trial, and becomes a stranger again holding the spot where they stand.
function Commands.beginEscort(actor, player)
    local accepted, result = transitionFactionMembership(actor, {
        expectedRecruited = false,
        recruited = true,
        order = "follow",
    }, player)
    if not accepted then return false, result end
    return true, "escort_started"
end

function Commands.endEscort(actor)
    local accepted, result = transitionFactionMembership(actor, {
        expectedRecruited = true,
        recruited = false,
        order = "stay",
    })
    if not accepted then return false, result end
    return true, "escort_ended"
end

function Commands.returnFactionTrial(actor, origin)
    if type(origin) ~= "table" or type(origin.factionId) ~= "string"
        or type(origin.factionRole) ~= "string" then
        return false, "invalid_recruitment_origin"
    end
    local accepted, result = transitionFactionMembership(actor, {
        origin = origin, phase = "return",
        expectedRecruited = true,
        recruited = false,
        clearFolk = true,
        folk = origin.folk,
        factionId = origin.factionId,
        factionRole = origin.factionRole,
        order = "faction_duty",
    })
    if not accepted then return false, result end
    return true, "returned_to_household"
end

function Commands.completeFactionTrial(actor, origin, player)
    if type(origin) ~= "table" or type(origin.factionId) ~= "string" then
        return false, "invalid_recruitment_origin"
    end
    local accepted, result, patient = transitionFactionMembership(actor, {
        origin = origin, phase = "complete",
        expectedRecruited = true,
        recruited = true,
        folk = origin.folk,
        folkFacts = origin.folkFacts,
        factionId = nil,
        factionRole = nil,
        order = "follow",
    }, player)
    if not accepted then return false, result end
    local function celebrate()
        if SC.Relationship and type(SC.Relationship.noteEvent) == "function" then
            SC.Relationship.noteEvent(result, "faction_recruited", {
                trust = 5, bond = 5, morale = 4, counter = "factionRecruitmentJoined",
            })
            Commands.persist(actor)
        end
        if SC.Diary and type(SC.Diary.noteRecruited) == "function" then
            pcall(SC.Diary.noteRecruited, actor, player)
        end
        if type(U().playUISound) == "function" then U().playUISound("UIAchievement") end
    end
    if patient then
        -- The ledger can still refuse the join. A retry replaces this command
        -- state, so only its own accepted receipt may award the relationship.
        local paid = false
        return true, "joined_permanently", function()
            if paid or states[actor] ~= result or not SC.FolkRescue.joined(patient, actor) then return false end
            paid = true
            celebrate()
            return true
        end
    end
    celebrate()
    return true, "joined_permanently"
end

function Commands.noteDowntime(actor, fact)
    if not actor or type(fact) ~= "table" then return false end
    local state = stateFor(actor)
    state.lastDowntime = U().copyShallow(fact)
    if SC.Relationship and type(SC.Relationship.noteWork) == "function" then
        SC.Relationship.noteWork(state, fact)
    end
    if SC.Objectives and type(SC.Objectives.noteEvent) == "function" then
        SC.Objectives.noteEvent(state, "worked", fact)
    end
    local _, entry = U().resolveActor(U().idOf(actor))
    writeStable(actor, entry, state)
    return true
end

function Commands.observeRelationship(actor, player, snapshot)
    if not actor or not player or not SC.Relationship
        or type(SC.Relationship.observe) ~= "function" then return false end
    local state = stateFor(actor)
    local beforeScore, beforeTier = SC.Relationship.score(state), SC.Relationship.tier(state)
    local ok, relationshipChanged, reason, observedEvents = pcall(
        SC.Relationship.observe, actor, player, snapshot, state)
    local changed = ok and relationshipChanged == true
    if ok and relationshipChanged == true and SC.Objectives
        and type(SC.Objectives.noteEvent) == "function" then
        for _, memory in ipairs(type(observedEvents) == "table" and observedEvents or {}) do
            if type(memory) == "table" then
                changed = SC.Objectives.noteEvent(state, memory.kind, memory) or changed
            end
        end
    end
    if ok and relationshipChanged == true and SC.Diary
        and type(SC.Diary.noteSharedEscape) == "function" then
        for _, memory in ipairs(type(observedEvents) == "table" and observedEvents or {}) do
            if type(memory) == "table" and memory.kind == "shared_escape" then
                pcall(SC.Diary.noteSharedEscape, actor, player)
                break
            end
        end
    end
    if SC.PersonalItems and type(SC.PersonalItems.observe) == "function" then
        local possessions, possessionChanged = SC.PersonalItems.observe(actor, state.possessions)
        state.possessions = possessions or state.possessions
        changed = possessionChanged == true or changed
    end
    if SC.Objectives and type(SC.Objectives.update) == "function" then
        changed = SC.Objectives.update(actor, state) or changed
    end
    if not changed then return false, ok and reason or relationshipChanged end
    local _, entry = U().resolveActor(U().idOf(actor))
    local persisted, persistenceReason = pcall(writeStable, actor, entry, state)
    if persisted then pcall(relationshipMilestone, actor, beforeScore, beforeTier, state, player) end
    return persisted == true, persisted and reason or persistenceReason
end

function Commands.export(actor)
    if not actor then return nil end
    local ok, state = pcall(function()
        return states[actor] or snapshotState(actor)
    end)
    if not ok then return nil, "command_export_copy_failed:" .. tostring(state) end
    local detached, copyReason = copyCommandState(state)
    if not detached then
        return nil, "command_export_copy_failed:" .. tostring(copyReason)
    end
    return {
        recruited = detached.recruited,
        folk = detached.folk,
        folkFacts = detached.folkFacts,
        formerBandit = detached.formerBandit,
        factionId = detached.factionId,
        factionRole = detached.factionRole,
        order = detached.order,
        commandSerial = detached.commandSerial,
        addonIntent = detached.addonIntent and SC.OrderRegistry.copyAddonIntent
            and SC.OrderRegistry.copyAddonIntent(detached.order, detached.addonIntent, detached.commandSerial) or nil,
        guardSide = detached.order == "guard" and SC.GuardPost.copySide(detached.guardSide) or nil,
        followDistance = detached.followDistance,
        scavenge = detached.scavenge,
        allowOverload = detached.allowOverload,
        rideWithPlayer = detached.rideWithPlayer,
        followCarSqlId = detached.followCarSqlId,
        workMode = detached.workMode,
        workTarget = detached.workTarget,
        returnOrder = detached.returnOrder,
        returnWorkMode = detached.returnWorkMode,
        moveMode = detached.moveMode,
        moveModeVersion = detached.moveModeVersion,
        combatMode = detached.combatMode,
        combatDoctrine = detached.combatDoctrine,
        weaponPriority = detached.weaponPriority,
        holdFire = detached.holdFire,
        group = detached.group,
        personality = detached.personality,
        personalityProfile = detached.personalityProfile,
        trust = detached.trust,
        bond = detached.bond,
        morale = detached.morale,
        stress = detached.stress,
        memories = detached.memories,
        background = detached.background,
        care = detached.care,
        reveals = detached.reveals,
        ritual = detached.ritual,
        tales = detached.tales,
        flavor = detached.flavor,
        timeTogetherMs = detached.timeTogetherMs,
        objectives = detached.objectives,
        possessions = detached.possessions,
        lastDowntime = detached.lastDowntime,
    }
end

function Commands.restore(actor, record)
    if not actor or type(record) ~= "table" then return false, "invalid_command_record" end
    local copied, state = pcall(snapshotState, actor, record)
    if not copied then
        return false, "command_restore_copy_failed:" .. tostring(state)
    end
    local initialized, reason = initializeCharacterState(actor, state)
    if not initialized then return false, reason end
    local previous = states[actor]
    local storage = snapshotStorage(actor, record)
    local persisted, persistenceReason = pcall(writeStable, actor, record, state)
    if not persisted then
        states[actor] = previous
        restoreStorage(actor, record, storage)
        return false, "command_restore_commit_failed:" .. tostring(persistenceReason)
    end
    states[actor] = state
    return true
end

function Commands.reset(actor)
    if SC.OrderRegistry.resetAddonOrders then SC.OrderRegistry.resetAddonOrders(actor) end
    if actor then
        states[actor] = nil
        temporaryStays[actor] = nil
        pendingBaseOrders[actor] = nil
    else
        states = setmetatable({}, { __mode = "k" })
        temporaryStays = setmetatable({}, { __mode = "k" })
        pendingBaseOrders = setmetatable({}, { __mode = "k" })
    end
    if SC.Relationship and type(SC.Relationship.reset) == "function" then
        SC.Relationship.reset(actor)
    end
    if SC.Objectives and type(SC.Objectives.reset) == "function" then
        SC.Objectives.reset(actor)
    end
    if SC.PersonalItems and type(SC.PersonalItems.reset) == "function" then
        SC.PersonalItems.reset(actor)
    end
end

SC.provideRole("orders", "Commands")
return Commands
