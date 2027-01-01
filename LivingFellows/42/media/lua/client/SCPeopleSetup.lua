-- SPDX-License-Identifier: MIT
-- Plain arrival data is validated before the native request. The same actor
-- initializer applies and verifies it before registry publication and reveal.
local SC = LivingFellows
local Setup = {}
SC.PeopleSetup = Setup

local identityFields = { gender = true, forename = true, surname = true,
    background = true, personality = true }
local appearanceFields = { outfit = true, skin = true, hair = true, hairColor = true,
    beard = true, clothes = true, bodyVisuals = true }
local needFields = { hunger = true, thirst = true, fatigue = true, stress = true }
local weaponFields = { type = true, loaded = true, ammo = true }

local function reject(path, code)
    return nil, code or "spawn_invalid", path
end

local function fieldError(value, allowed, path)
    if type(value) ~= "table" or getmetatable(value) ~= nil then return path end
    for name in pairs(value) do
        if not allowed[name] then return path .. "." .. tostring(name) end
    end
end

local function bounded(value, low, high, whole)
    return SC.StableValue.isFinite(value) and value >= low and value <= high
        and (not whole or math.floor(value) == value)
end

local function scriptItem(kind)
    local manager = type(getScriptManager) == "function" and getScriptManager() or nil
    local okay, script = SC.Call.method(manager, "FindItem", kind)
    if okay and script and select(2, SC.Call.method(script, "getFullName")) == kind then return script end
end

local function kindList(value, path, maximum, convert)
    if value == nil then return nil end
    if type(value) ~= "table" or getmetatable(value) ~= nil then return reject(path) end
    local valid, count = SC.StableValue.denseArray(value, path, reject, maximum, 0)
    if not valid then return reject(path) end
    local result = {}
    for index = 1, count do
        local at = path .. "[" .. index .. "]"
        local entry, detail, field = convert(value[index], at)
        if entry == nil then return reject(field or detail or at) end
        result[index] = entry
    end
    return result
end

local function itemType(value, path)
    local kind = SC.FolkDefinition.copyItemType(value, path)
    if kind and scriptItem(kind) then return kind end
end

Setup.itemType = itemType

-- Why an item can't be drawn on a body, or nil when it can. The game adds a
-- body visual through its ClothingItem and knows one item for each. Body
-- locations don't count here.
local function visualProblem(value)
    local kind = SC.FolkDefinition.copyItemType(value, "bodyVisuals")
    if not kind then return "must be an exact item type, such as Base.Apron_White" end
    local script = scriptItem(kind)
    if not script then return "(" .. kind .. ") is not an item the game knows. Check the module, spelling and capitals" end
    local visual = select(2, SC.Call.method(script, "getClothingItem"))
    if type(visual) ~= "string" or visual == "" then return "(" .. kind .. ") has no ClothingItem, so there is nothing to draw" end
    local found, asset = SC.Call.method(script, "getClothingItemAsset")
    if found and not asset then return "(" .. kind .. ") has the ClothingItem " .. visual .. ", but its clothing file didn't load" end
    local read, owner = SC.Call.method(getScriptManager(), "getItemTypeForClothingItem", visual)
    if read and owner ~= kind then
        return "(" .. kind .. ") shares the ClothingItem " .. visual .. " with " .. tostring(owner) .. ". Give each item its own"
    end
end

local function visualType(value)
    if visualProblem(value) == nil then return value end
end

-- The sentence an author reads for one refused entry of the list.
function Setup.visualRule(list, index)
    local kind = type(list) == "table" and rawget(list, index)
    for earlier = 1, index - 1 do
        if kind ~= nil and rawget(list, earlier) == kind then return "(" .. tostring(kind) .. ") is in the list twice" end
    end
    return visualProblem(kind)
end

-- The game keeps a tint for clothes that can't be tinted too, so a style read from
-- worn clothes often has fields the item doesn't support. Name the field before anyone
-- arrives. An item whose model isn't ready yet is checked when it is put on.
local function styleField(script, entry, path)
    if entry.tint == nil and entry.texture == nil and entry.baseTexture == nil then return nil end
    local found, asset = SC.Call.method(script, "getClothingItemAsset")
    if not found or not asset then return nil end
    for field, getter in pairs({ texture = "getTextureChoices", baseTexture = "getBaseTextures" }) do
        if entry[field] ~= nil then
            local _, list = SC.Call.method(asset, getter)
            local counted, count = SC.Call.method(list, "size")
            if counted and type(count) == "number" and entry[field] >= count then return path .. "." .. field end
        end
    end
    if entry.tint ~= nil then
        local read, tintable = SC.Call.method(asset, "getAllowRandomTint")
        if read and tintable == false then return path .. ".tint" end
    end
end

local function clothing(value, path)
    local entry, _, field = SC.FolkDefinition.copyClothing(value, path)
    if not entry then return nil, field end
    if type(entry) == "string" then entry = { type = entry } end
    local script = scriptItem(entry.type)
    if not script or not select(2, SC.Call.method(script, "getBodyLocation")) then return nil, path end
    local unsupported = styleField(script, entry, path)
    if unsupported then return nil, unsupported end
    return entry
end

local function identityOf(value)
    local field = fieldError(value, identityFields, "identity")
    if field then return reject(field) end
    if value.gender ~= "female" and value.gender ~= "male" then return reject("identity.gender") end
    if value.personality ~= nil and not SC.FolkDefinition.isPersonality(value.personality) then
        return reject("identity.personality")
    end
    local background = value.background and SC.Background.normalizeProfession(value.background)
    if value.background ~= nil and not background then return reject("identity.background") end
    local result = { gender = value.gender, personality = value.personality, background = background }
    for _, name in ipairs({ "forename", "surname" }) do
        local raw = value[name]
        if raw ~= nil then
            local clean, reason = SC.AddonText.copy(raw, 48)
            if not clean then return reject("identity." .. name, reason) end
            result[name] = clean
        end
    end
    return result
end

local function appearanceOf(value)
    if value == nil then return {} end
    local field = fieldError(value, appearanceFields, "appearance")
    if field then return reject(field) end
    for _, key in ipairs({ "outfit", "hair", "beard" }) do
        if value[key] ~= nil and not SC.StableValue.isAddonText(value[key], 96) then
            return reject("appearance." .. key)
        end
    end
    if value.skin ~= nil and not bounded(value.skin, 0, 31, true) then return reject("appearance.skin") end
    local tint
    if value.hairColor ~= nil then
        local color, _, colorPath = SC.FolkDefinition.copyTint(value.hairColor, "appearance.hairColor")
        if not color then return reject(colorPath or "appearance.hairColor") end
        tint = color
    end
    local clothes, reason, path = kindList(value.clothes, "appearance.clothes", 24, clothing)
    if reason then return nil, reason, path end
    local wornTypes = {}
    for index, entry in ipairs(clothes or {}) do
        if wornTypes[entry.type] then return reject("appearance.clothes[" .. index .. "]") end
        wornTypes[entry.type] = true
    end
    local visuals, visualReason, visualPath = kindList(value.bodyVisuals, "appearance.bodyVisuals", 8, visualType)
    if visualReason then return nil, visualReason, visualPath end
    local drawn = {}
    for index, kind in ipairs(visuals or {}) do
        if drawn[kind] then return reject("appearance.bodyVisuals[" .. index .. "]") end
        drawn[kind] = true
    end
    return { outfit = value.outfit, skin = value.skin, hair = value.hair, beard = value.beard,
        hairColor = tint, clothes = clothes, bodyVisuals = visuals }
end

local function needsOf(value)
    if value == nil then return nil end
    local field = fieldError(value, needFields, "needs")
    if field then return reject(field) end
    local result = {}
    for name, amount in pairs(value) do
        if not bounded(amount, 0, 1, false) then return reject("needs." .. name) end
        result[name] = amount
    end
    return result
end

-- A starting relationship and skills: the checks Folk definitions share
-- (SCFolkDefinition).
local function relationshipOf(value, storyStart)
    if value == nil then return nil end
    -- Set the Family threshold once. The saved relationship takes over
    -- after arrival, including any trust the player later loses.
    if storyStart and value == "family" then return { trust = 80, bond = 80 } end
    local copy, path = SC.FolkDefinition.copyRelationship(value)
    if not copy then return reject(path) end
    return copy
end

local function skillsOf(value)
    if value == nil then return nil end
    local copy, path = SC.FolkDefinition.copySkills(value)
    if not copy then return reject(path) end
    return copy
end

local function weaponOf(value)
    if value == nil then return nil end
    local field = fieldError(value, weaponFields, "weapon")
    if field then return reject(field) end
    local kind = SC.FolkDefinition.copyItemType(value.type, "weapon.type")
    local script = kind and scriptItem(kind)
    if not script or not ItemType or select(2, SC.Call.method(script, "isItemType", ItemType.WEAPON)) ~= true then
        return reject("weapon.type")
    end
    if value.loaded ~= nil and type(value.loaded) ~= "boolean" then return reject("weapon.loaded") end
    if value.ammo ~= nil and not bounded(value.ammo, 0, 60, true) then return reject("weapon.ammo") end
    if (value.loaded or value.ammo ~= nil) and select(2, SC.Call.method(script, "isRanged")) ~= true then
        return reject(value.ammo ~= nil and "weapon.ammo" or "weapon.loaded")
    end
    return { type = kind, loaded = value.loaded, ammo = value.ammo }
end

function Setup.validate(request, noteOwner, storyStart)
    local identity, reason, path = identityOf(request.identity)
    if not identity then return nil, reason, path end
    local appearance
    appearance, reason, path = appearanceOf(request.appearance)
    if not appearance then return nil, reason, path end
    local health = request.health
    if health ~= nil and not bounded(health, 25, 100, false) then return reject("health") end
    local needs, skills, kit, weapon
    needs, reason, path = needsOf(request.needs)
    if reason then return nil, reason, path end
    skills, reason, path = skillsOf(request.skills)
    if reason then return nil, reason, path end
    local function kitItem(value, field)
        if noteOwner and SC.Notes and type(value) == "table" then
            return SC.Notes.reference(noteOwner, SC.FolkDefinition.noteName(value))
        end
        return itemType(value, field)
    end
    kit, reason, path = kindList(request.kit, "kit", 20, kitItem)
    if reason then return nil, reason, path end
    weapon, reason, path = weaponOf(request.weapon)
    if reason then return nil, reason, path end
    local relationship
    relationship, reason, path = relationshipOf(request.relationship, storyStart)
    if reason then return nil, reason, path end
    return { identity = identity, appearance = appearance, health = health,
        needs = needs, skills = skills, kit = kit, weapon = weapon, relationship = relationship }
end

function Setup.captureBodyVisuals(actor)
    local _, visual = SC.Call.method(actor, "getHumanVisual")
    local _, overlays = SC.Call.method(visual, "getBodyVisuals")
    local count = SC.NativeList.size(overlays)
    if count < 1 then return nil end
    local result = {}
    for offset = 0, math.min(count, 8) - 1 do
        local overlay = SC.NativeList.get(overlays, offset)
        local _, kind = SC.Call.method(overlay, "getItemType")
        if SC.FolkDefinition.copyItemType(kind, "bodyVisuals") then result[#result + 1] = kind end
    end
    return #result > 0 and result or nil
end

function Setup.validateBodyVisuals(value)
    return kindList(value, "bodyVisuals", 8, SC.FolkDefinition.copyItemType)
end

function Setup.restoreBodyVisuals(actor, expected, allowMissing)
    if expected == nil then return true end
    local _, visual = SC.Call.method(actor, "getHumanVisual")
    local _, overlays = SC.Call.method(visual, "getBodyVisuals")
    if not overlays or not SC.Call.method(overlays, "clear") then return false, "bodyVisuals" end
    local count = 0
    for index, kind in ipairs(expected) do
        if not allowMissing or visualType(kind) then
            local applied, overlay = SC.Call.method(visual, "addBodyVisualFromItemType", kind)
            if not applied or not overlay or select(2, SC.Call.method(overlay, "getItemType")) ~= kind then
                return false, "bodyVisuals[" .. index .. "]"
            end
            count = count + 1
        end
    end
    return SC.NativeList.size(overlays) == count and SC.Call.method(actor, "resetModelNextFrame"), "bodyVisuals"
end

local function prepareVitals(actor, setup)
    if setup.health == nil and setup.needs == nil then return true end
    local health = setup.health
    if health ~= nil then
        local _, body = SC.Call.method(actor, "getBodyDamage")
        local _, current = SC.Call.method(body, "getOverallBodyHealth")
        if not bounded(current, 25, 100, false) or current < health - 0.1 then return false, "health" end
        if current > health and not SC.Call.method(body, "ReduceGeneralHealth", current - health) then
            return false, "health"
        end
        if not SC.Call.method(body, "calculateOverallHealth") then return false, "health" end
    end
    local vitals = SC.Vitals.capture(actor, setup.needs and setup.needs.stress ~= nil)
    if not vitals or (health and math.abs(vitals.overallHealth - health) > 0.5) then return false, "health" end
    for need, value in pairs(setup.needs or {}) do
        if vitals[need] == nil then return false, "needs." .. need end
        vitals[need] = value
    end
    if not SC.Vitals.apply(actor, vitals) then return false, "needs" end
    return true
end

local function prepareAppearance(actor, appearance)
    if appearance.outfit ~= nil
        and select(2, SC.Call.method(actor, "getOutfitName")) ~= appearance.outfit then
        return false, "appearance.outfit"
    end
    if appearance.skin ~= nil or appearance.hair or appearance.beard or appearance.hairColor then
        local color = appearance.hairColor
        local nativeColor = color and { r = color[1], g = color[2], b = color[3], a = 1 }
        if not SC.Persistence.applyAppearance(actor, {
            skinTextureIndex = appearance.skin, hairModel = appearance.hair, beardModel = appearance.beard,
            hairColor = nativeColor, naturalHairColor = nativeColor,
        }) then return false, "appearance" end
    end
    if appearance.clothes ~= nil and #appearance.clothes > 0 then
        local okay, index = SC.Actor.wearArrivalClothes(actor, appearance.clothes)
        if not okay then return false, index and "appearance.clothes[" .. index .. "]" or "appearance.clothes" end
    end
    local okay, field = Setup.restoreBodyVisuals(actor, appearance.bodyVisuals)
    if not okay then return false, "appearance." .. field end
    return true
end

local function loadFirearm(item)
    local _, magazineCapacity = SC.Call.method(item, "getMaxAmmo")
    local _, hasChamber = SC.Call.method(item, "haveChamber")
    if type(magazineCapacity) ~= "number" or magazineCapacity < 1 then return false end
    local read, magazine = SC.Call.method(item, "getMagazineType")
    if not read then return false end
    SC.OddballKit.loadFirearm(item, magazineCapacity + (hasChamber == true and 1 or 0))
    return select(2, SC.Call.method(item, "getCurrentAmmoCount")) == magazineCapacity
        and (hasChamber ~= true or select(2, SC.Call.method(item, "isRoundChambered")) == true)
        and (magazine == nil or tostring(magazine) == ""
            or select(2, SC.Call.method(item, "isContainsClip")) == true)
end

local function addReserve(inventory, weapon, count)
    if not count or count == 0 then return true end
    local _, ammo = SC.Call.method(weapon, "getAmmoType")
    local read, key = SC.Call.method(ammo, "getItemKey")
    if not read or key == nil or tostring(key) == "" then return false end
    local kind = tostring(key)
    for _ = 1, count do
        local okay, added = SC.Call.method(inventory, "AddItem", kind)
        if not okay or select(2, SC.Call.method(added, "getFullType")) ~= kind then return false end
    end
    return true
end

local function prepareItems(actor, setup)
    if not setup.kit and not setup.weapon then return true end
    local _, inventory = SC.Call.method(actor, "getInventory")
    if not inventory then return false, "kit" end
    for index, kind in ipairs(setup.kit or {}) do
        local input = kind
        if SC.Notes and string.find(kind, ":", 1, true) then input = SC.Notes.createKey(kind) end
        local okay, item = false, nil
        if input then okay, item = SC.Call.method(inventory, "AddItem", input) end
        if not okay or not item then return false, "kit[" .. index .. "]" end
    end
    local spec = setup.weapon
    if not spec then return true end
    local okay, item = SC.Call.method(inventory, "AddItem", spec.type)
    if not okay or not SC.GameplayUtil.instanceOf(item, "HandWeapon") then return false, "weapon.type" end
    if spec.loaded and not loadFirearm(item) then return false, "weapon.loaded" end
    if not addReserve(inventory, item, spec.ammo) then return false, "weapon.ammo" end
    if not SC.Call.method(actor, "setPrimaryHandItem", item)
        or select(2, SC.Call.method(actor, "getPrimaryHandItem")) ~= item then return false, "weapon" end
    if select(2, SC.Call.method(item, "isRequiresEquippedBothHands")) == true
        and (not SC.Call.method(actor, "setSecondaryHandItem", item)
            or select(2, SC.Call.method(actor, "getSecondaryHandItem")) ~= item) then return false, "weapon" end
    return true
end

-- Command state reads trust and bond from the record's saved personality
-- the first time it is built for the new actor.
local function startingState(archetype, relationship)
    if not archetype and not relationship then return nil end
    local personality = {}
    if archetype then personality.profile = { version = 2, archetype = archetype } end
    if relationship then personality.trust, personality.bond = relationship.trust, relationship.bond end
    return { personality = personality }
end

-- An add-on household member (lf.groups.define) gets the same
-- personality, starting relationship, appearance and skills as a spawned
-- person; withItems: their kit and weapon too (otherwise LF's role gear).
function Setup.startingPersonality(setup)
    local state = startingState(setup.identity.personality, setup.relationship)
    return state and state.personality or nil
end

function Setup.apply(actor, setup, withItems)
    local okay, field = prepareAppearance(actor, setup.appearance)
    if not okay then return false, field end
    if setup.skills and #setup.skills > 0 and not SC.Persistence.applySkills(actor, setup.skills) then
        return false, "skills"
    end
    if withItems then return prepareItems(actor, setup) end
    return true
end

function Setup.profile(id, recruited, source, key, setup)
    local authored, appearance = setup.identity, setup.appearance
    local identity = { gender = authored.gender, outfit = appearance.outfit }
    if authored.forename == nil or authored.surname == nil then
        local selected, reason = SC.Spawn.generateIdentity({ gender = authored.gender, allowFamous = false })
        if not selected then return nil, reason end
        identity.forename, identity.surname, identity.visualSeed = selected.forename, selected.surname, selected.visualSeed
    end
    for _, name in ipairs({ "forename", "surname" }) do
        local value = authored[name]
        if type(value) == "table" then
            identity.nameText = identity.nameText or {}
            identity.nameText[name] = value
        end
        if value ~= nil then
            identity[name] = SC.AddonText.resolve(value, 48)
            if not identity[name] then return nil, "spawn_invalid", "identity." .. name end
        end
    end
    return {
        id = id, recruited = recruited, source = source, key = key, identity = identity,
        background = authored.background and { profession = authored.background } or nil,
        state = startingState(authored.personality, setup.relationship),
        dressFromAppearance = appearance.outfit == nil and appearance.clothes ~= nil,
        initialize = function(actor)
            local okay, field = prepareAppearance(actor, appearance)
            if not okay then return false, field end
            okay, field = prepareVitals(actor, setup)
            if not okay then return false, field end
            if setup.skills and #setup.skills > 0 and not SC.Persistence.applySkills(actor, setup.skills) then
                return false, "skills"
            end
            return prepareItems(actor, setup)
        end,
    }
end
