-- SPDX-License-Identifier: MIT

if LivingFellows == nil then
    LivingFellows = {}
end

local SC = LivingFellows

SC.Identity = SC.Identity or {
    displayName = "Living Fellows",
    modId = "LivingFellows",
    release = "0.27.486",
    gameVersion = "42.23.0",
    bridgeProtocol = "42.22-isocompanion-41",
    worldSaveKey = "SC_WorldV1",
    -- Schema 3 moves the complete world document out of character ModData.
    -- Inventory nodes retain their independent schema-2 representation.
    saveSchema = 3,
}
SC.Identity.providers = {
    native = "iso-companion",
    experimental = "experimental-npc-player",
    test = "test",
}

SC.Modules = SC.Modules or {}
SC.State = SC.State or {
    generation = 0,
    active = false,
    disabledReason = nil,
}

-- Core asks for capabilities by role. Features register their own slot names.
SC.RoleContracts = SC.RoleContracts or {
    camp = {
        kind = "single",
        members = {
            "active", "admitsWork", "admitsStairTransit", "allowsFloorTransit", "barricadeJobCurrent", "isInside",
            "isOutdoorSquare", "job", "noteWorkAccessChanged", "restriction", "watchMovementPermitted",
        },
    },
    orders = { kind = "single", members = { "peek", "restore" } },
    roads = {
        kind = "single",
        members = { "escapeRouteAllowed", "plan", "planAvoidingAll", "returnEntryObserved", "stalledReturnPathKey" },
    },
    campThreats = { kind = "single", members = { "peek" } },
    homeApproach = { kind = "single", members = { "campUnchanged", "current", "finalApproachFor" } },
    expeditionReturn = { kind = "single", members = { "stalledReturnReceiptFor" } },
    crowdYield = { kind = "single", members = { "crowdYield", "crowdYieldClear" } },
    nearbySpeech = { kind = "single", members = { "sayNearPlayer" } },
    companionControls = {
        kind = "single",
        members = { "selectedActor", "steerHotkey" },
        values = { "DEFAULT_STEER_HOTKEY" },
    },
    attackState = { kind = "single", members = { "underAttack" } },
    combatIntent = { kind = "single", members = { "peek" } },
    spacingDiagnostics = { kind = "single", members = { "debug" } },
    bookedRides = {
        kind = "list",
        order = { "PickupService", "TaxiService" },
        members = { "allowsBookedPassenger" },
    },
    drivingFitness = { kind = "single", members = { "isImpairedDriver" } },
    rideDefense = { kind = "single", members = { "canDefend" } },
    roadParkingFit = { kind = "single", members = { "footprint" } },
    seatingRestrictions = { kind = "single", members = { "groupForActor" } },
    spacingReset = { kind = "single", members = { "reset" } },
    vehicleReservations = { kind = "single", members = { "mayDrive" } },
    campRelations = { kind = "single", members = { "relation" } },
    detentionState = { kind = "single", members = { "savedFacts" } },
    externalFollowerOwnership = { kind = "single", members = { "owns" } },
    externalNpcRecognition = { kind = "single", members = { "owns", "relationship" } },
    addonNpcRecognition = { kind = "single", members = { "owns", "relationship", "isAttacking", "noteHit" } },
    hostileNpcOwnership = { kind = "single", members = { "owns", "relationship" } },
    personalOwnership = { kind = "single", members = { "personalRecord", "isProtected" } },
    recruitArrival = { kind = "single", members = { "attempted", "ready", "spawned", "wants" } },
    spawnPlacement = { kind = "single", members = { "chooseSpawnSquare" } },
    speechIdentity = { kind = "single", members = { "assign", "forRecord", "normalize", "reset" } },
    stairThreats = { kind = "single", members = { "incoming" } },
    survivorGroups = { kind = "single", members = { "group", "list", "preparePartyAllyCheck", "relationshipBetween" } },
    survivorIdentity = { kind = "single", members = { "savedFacts", "savedId", "nameParts" } },
    terminalPower = { kind = "single", members = { "powered" } },
    meleeRules = { kind = "single", members = { "meleeRange", "friendlyFireBlocked" } },
    companionSpeech = { kind = "single", members = { "say", "lastSpokenAt" } },
    exerciseActivity = { kind = "single", members = { "isActive", "interrupt" } },
    campRecipes = { kind = "single", members = { "recipe", "validSurface" } },
    careActions = { kind = "single", members = { "after", "before", "create", "guardDrying", "handles", "valid" } },
    verifiedTransfer = { kind = "single", members = { "transferVerified" } },
    bedExitNotice = { kind = "single", members = { "noteNativeBedExit" } },
    washReturn = { kind = "single", members = { "returnContainerAllowed" } },
    cleaningWork = { kind = "single", members = { "canMixCleaning" } },
    cleaningSupplies = { kind = "single", members = { "inspect" } },
    generatorFuelling = { kind = "single", members = { "canContinue", "recordTransfer" } },
    generatorServicing = { kind = "single", members = { "canContinue" } },
    vehicleUpkeep = { kind = "single", members = { "canContinue", "canApproach", "canFill" } },
    vehicleFuelling = { kind = "single", members = { "canContinue" } },
}

SC._roleRegistry = SC._roleRegistry or {
    owners = {}, registered = {}, lists = {}, invalid = {}, empty = {},
}
local roles = SC._roleRegistry

local function rejectRole(role, reason)
    local name = tostring(role)
    local message = "[LivingFellows/roles] " .. name .. " " .. reason
    if SC_TEST then error(message, 3) end
    if not roles.invalid[name] then
        roles.invalid[name] = true
        if type(print) == "function" then print(message) end
    end
    return false
end

function SC.provideRole(role, owner)
    local contract = SC.RoleContracts[role]
    if not contract then return rejectRole(role, "undeclared role") end
    if type(owner) ~= "string" or owner == "" then
        return rejectRole(role, "invalid owner")
    end
    if contract.kind == "single" then
        local current = roles.owners[role]
        if current and current ~= owner then return rejectRole(role, "role already has an owner") end
        roles.owners[role] = owner
        return true
    end

    local permitted
    for _, slot in ipairs(contract.order) do
        if slot == owner then permitted = true break end
    end
    if not permitted then return rejectRole(role, "owner is absent from the role order") end

    local registered = roles.registered[role]
    if not registered then
        registered = {}
        roles.registered[role] = registered
    end
    if registered[owner] then return true end
    registered[owner] = true
    local ordered = {}
    for _, slot in ipairs(contract.order) do
        if registered[slot] then ordered[#ordered + 1] = slot end
    end
    roles.lists[role] = ordered
    return true
end

function SC.role(role)
    local owner = roles.owners[role]
    if owner then return SC[owner] end
    if not SC.RoleContracts[role] then rejectRole(role, "undeclared role") end
    return nil
end

function SC.roleProviders(role)
    local ordered = roles.lists[role]
    if ordered then return ordered end
    if not SC.RoleContracts[role] then rejectRole(role, "undeclared role") end
    return roles.empty
end

return SC
