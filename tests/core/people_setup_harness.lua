-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local setup = assert(SC.PeopleSetup)
local passed = 0
local function check(value, message)
    assert(value, message)
    passed = passed + 1
end

ItemType = { WEAPON = "weapon" }
Perks = { MAX = {}, None = {} }
function Perks.FromString(name)
    if name ~= "Doctor" then return Perks.MAX end
    return { getId = function() return "Doctor" end }
end
local kinds = {
    ["Base.Bullets9mm"] = {},
    ["Base.Pistol"] = { weapon = true, ranged = true },
    ["Base.Crowbar"] = { weapon = true },
    ["Base.Bandage"] = {},
    ["Base.Tshirt_DefaultTEXTURE"] = { clothes = true },
    ["Base.JacketLong_Doctor"] = { clothes = true, asset = { tint = false, choices = 1, base = 0 } },
    ["Base.Tshirt_TINT"] = { clothes = true, asset = { tint = true, choices = 0, base = 3 } },
    ["Base.MakeUp_CamoFullFace1"] = { visual = "Camo", asset = { tint = false, choices = 0, base = 0 } },
    ["My.Stump_L"] = { visual = "Stump_L", asset = { tint = false, choices = 0, base = 0 } },
    ["My.Stump_R"] = { visual = "Stump_R", asset = { tint = false, choices = 0, base = 0 } },
    ["My.NoFile"] = { visual = "Lost" },
    ["My.Copy"] = { visual = "Stump_L", asset = { tint = false, choices = 0, base = 0 } },
}
local function findItem(_, name)
    local kind = kinds[name]
    if not kind then return nil end
    return {
        getFullName = function() return name end,
        getBodyLocation = function() return kind.clothes and "Torso" or nil end,
        getClothingItem = function() return kind.visual end,
        getClothingItemAsset = function()
            local function list(count) return { size = function() return count end } end
            return kind.asset and { getAllowRandomTint = function() return kind.asset.tint end,
                getTextureChoices = function() return list(kind.asset.choices) end,
                getBaseTextures = function() return list(kind.asset.base) end } or nil
        end,
        isItemType = function(self, category) return kind.weapon == true and category == ItemType.WEAPON end,
        isRanged = function() return kind.ranged == true end,
    }
end
local clothingOwner = { Camo = "Base.MakeUp_CamoFullFace1", Stump_L = "My.Stump_L", Stump_R = "My.Stump_R", Lost = "My.NoFile" }
function getScriptManager() return { FindItem = findItem,
    getItemTypeForClothingItem = function(_, name) return clothingOwner[name] end } end

SC.Background = { normalizeProfession = function(value) return value == "nurse" and value or nil end }
SC.Spawn = { generateIdentity = function(options)
    check(options.gender == "female", "requested gender reaches the stock generator")
    return { forename = "Nora", surname = "Pike", visualSeed = 37 }
end }
SC.Actor = { wearArrivalClothes = function(_, clothes)
    check(clothes[1].type == "Base.Tshirt_DefaultTEXTURE" and clothes[1].tint[3] == 0.7,
        "exact worn type and authored color")
    return true
end }
SC.Persistence = {
    applyAppearance = function(_, appearance)
        check(appearance.skinTextureIndex == 2 and appearance.hairColor.g == 0.5, "native appearance input")
        return true
    end,
    applySkills = function(_, skills)
        check(#skills == 1 and skills[1].id == "Doctor" and skills[1].level == 3, "canonical skill list")
        return true
    end,
}
SC.Vitals = {
    capture = function(actor, stress)
        return { overallHealth = actor.health, hunger = 0, fatigue = 0, stress = stress and 0 or nil }
    end,
    apply = function(actor, value)
        check(value.overallHealth == 65 and value.hunger == 0.4 and value.stress == 0.5,
            "explicit needs and native post-damage health")
        actor.vitals = value
        return true
    end,
}
SC.GameplayUtil = { instanceOf = function(object, kind)
    return kind == "HandWeapon" and object and kinds[object.kind].weapon == true
end }
SC.OddballKit = { loadFirearm = function(item, rounds)
    item.loaded = rounds - 1
    item.chambered = true
    item.clip = true
end }

local owner = {}
local body = {
    getOverallBodyHealth = function() return owner.health end,
    ReduceGeneralHealth = function(_, damage) owner.health = owner.health - damage end,
    calculateOverallHealth = function() return owner.health end,
}
local overlayList = { size = function(self) return #self end,
    get = function(self, index) return self[index + 1] end,
    clear = function(self) while #self > 0 do self[#self] = nil end end }
local visual = {
    getBodyVisuals = function() return overlayList end,
    addBodyVisualFromItemType = function(_, kind)
        local item = { getItemType = function() return kind end }
        overlayList[#overlayList + 1] = item
        return item
    end,
}
local items = {}
local inventory = {
    AddItem = function(_, kind)
        local item = { kind = kind,
            getFullType = function(self) return self.kind end,
            getAmmoType = function() return { getItemKey = function() return "Base.Bullets9mm" end } end,
            getCurrentAmmoCount = function(self) return self.loaded or 0 end,
            getMaxAmmo = function() return 15 end,
            getMagazineType = function() return "Base.9mmClip" end,
            isContainsClip = function(self) return self.clip == true end,
            haveChamber = function() return true end,
            isRoundChambered = function(self) return self.chambered end,
            isRequiresEquippedBothHands = function() return false end,
        }
        items[#items + 1] = item
        return item
    end,
}
owner.health = 100
function owner:getBodyDamage() return body end
function owner:getHumanVisual() return visual end
function owner:getInventory() return inventory end
function owner:setPrimaryHandItem(item) self.primary = item end
function owner:getPrimaryHandItem() return self.primary end
function owner:resetModelNextFrame() end

local request = {
    identity = { gender = "female", surname = "Price", background = "nurse", personality = "caring" },
    appearance = { skin = 2, hairColor = { 0.2, 0.5, 0.7 },
        clothes = { { type = "Base.Tshirt_DefaultTEXTURE", tint = { 0.2, 0.5, 0.7 } } },
        bodyVisuals = { "Base.MakeUp_CamoFullFace1" },
    },
    kit = { "Base.Bandage" }, weapon = { type = "Base.Pistol", loaded = true, ammo = 10 },
    health = 65, needs = { hunger = 0.4, stress = 0.5 }, skills = { Doctor = 3 },
}
local approved = assert(setup.validate(request))
request.appearance.clothes[1].tint[3] = 1
local profile = assert(setup.profile("sc-people-test", true, "test.people", "nora", approved))
check(profile.identity.forename == "Nora" and profile.identity.surname == "Price"
    and profile.dressFromAppearance == true and profile.restored == nil, "appearance keeps ordinary recruitment")
check(profile.source == "test.people" and profile.key == "nora"
    and profile.state.personality.profile.archetype == "caring"
    and profile.state.personality.profile.version == 2, "source, key and versioned personality")
check(profile.initialize(owner), "authored actor admitted")
check(#items == 12 and items[1].kind == "Base.Bandage" and owner.primary == items[2]
    and items[2].loaded == 15 and items[2].chambered, "native weapon is fully loaded with separate reserve")
for index = 3, 12 do
    check(items[index].kind == "Base.Bullets9mm", "exact reserve ammo type")
end
check(setup.captureBodyVisuals(owner)[1] == "Base.MakeUp_CamoFullFace1", "body visual is directly observable")

local function invalid(value, at)
    local accepted, reason, field = setup.validate(value)
    check(accepted == nil and reason == "spawn_invalid" and field == at, "expected refusal for " .. at)
end
invalid({ identity = { gender = "unknown" } }, "identity.gender")
local identity = { gender = "female" }
local before = #items
local unloaded = assert(setup.validate({
    identity = identity, weapon = { type = "Base.Pistol", loaded = false, ammo = 1 },
}))
local second = assert(setup.profile("sc-people-two", true, "test.people", "second", unloaded))
check(second.initialize(owner) and #items == before + 2 and owner.primary.loaded == nil
    and items[before + 2].kind == "Base.Bullets9mm", "unloaded weapon can carry reserve rounds")
local outfit = assert(setup.validate({ identity = identity, appearance = { outfit = "Doctor" } }))
local dressed = assert(setup.profile("sc-people-three", true, "test.people", "third", outfit))
function owner:getOutfitName() return "Generic01" end
local result, field = dressed.initialize(owner)
check(result == false and field == "appearance.outfit", "a native fallback cannot accept the wrong authored outfit")
function owner:getOutfitName() return "Doctor" end
check(dressed.initialize(owner), "matching native outfit is accepted")
invalid({ identity = identity, weapon = { type = "Base.Pistol", ammo = 61 } }, "weapon.ammo")
invalid({ identity = identity, health = 24 }, "health")
invalid({ identity = identity, needs = { stress = 1.1 } }, "needs.stress")
invalid({ identity = identity, skills = { Missing = 3 } }, "skills.Missing")
invalid({ identity = identity, kit = { "Base.Missing" } }, "kit[1]")
invalid({ identity = identity, weapon = { type = "Base.Bandage" } }, "weapon.type")
invalid({ identity = identity, appearance = { clothes = { "Base.Bandage" } } }, "appearance.clothes[1]")
-- A style the item can't have is refused at its own field, before anyone arrives.
local function styled(kind, field, value) return { identity = identity, appearance = { clothes = { "Base.Tshirt_DefaultTEXTURE", { type = kind, [field] = value } } } } end
invalid(styled("Base.JacketLong_Doctor", "tint", { 1, 1, 1 }), "appearance.clothes[2].tint")
invalid(styled("Base.JacketLong_Doctor", "baseTexture", 0), "appearance.clothes[2].baseTexture")
invalid(styled("Base.JacketLong_Doctor", "texture", 1), "appearance.clothes[2].texture")
invalid(styled("Base.Tshirt_TINT", "baseTexture", 3), "appearance.clothes[2].baseTexture")
for _, fits in ipairs({ styled("Base.JacketLong_Doctor", "texture", 0), styled("Base.Tshirt_TINT", "tint", { 1, 0, 0 }),
    styled("Base.Tshirt_TINT", "baseTexture", 2), styled("Base.Tshirt_DefaultTEXTURE", "tint", nil) }) do
    fits.appearance.clothes[1] = nil fits.appearance.clothes = { fits.appearance.clothes[2] }
    check(SC.PeopleSetup.validate(fits) ~= nil, "a style the item has is accepted")
end
invalid({ identity = identity, weapon = { type = "Base.Crowbar", loaded = true } }, "weapon.loaded")

-- Body visuals: two are fine, and each fault is refused at its own entry, in words.
local function drawn(list) return { identity = identity, appearance = { bodyVisuals = list } } end
local pair = assert(setup.validate(drawn({ "My.Stump_L", "My.Stump_R" })), "two stumps are accepted")
check(#pair.appearance.bodyVisuals == 2, "both are kept")
for _, case in ipairs({
    { { "My.Stump_L", "My.Nope" }, 2, "(My.Nope) is not an item the game knows" },
    { { "Base.Bandage" }, 1, "(Base.Bandage) has no ClothingItem" },
    { { "My.Stump_R", "My.NoFile" }, 2, "(My.NoFile) has the ClothingItem Lost, but its clothing file didn't load" },
    { { "My.Copy", "My.Stump_R" }, 1, "(My.Copy) shares the ClothingItem Stump_L with My.Stump_L" },
    { { "My.Stump_L", "My.Stump_L" }, 2, "(My.Stump_L) is in the list twice" },
    { { 7 }, 1, "must be an exact item type" },
}) do
    invalid(drawn(case[1]), "appearance.bodyVisuals[" .. case[2] .. "]")
    local rule = tostring(setup.visualRule(case[1], case[2]))
    check(string.find(rule, case[3], 1, true) == 1, "the author reads: " .. rule)
end
check(setup.visualRule({ "My.Stump_L", "My.Stump_R" }, 2) == nil, "nothing to say about a good one")
-- A load leaves out what can't be drawn any more and keeps the rest.
check(setup.restoreBodyVisuals(owner, { "My.Gone", "My.Copy", "My.Stump_R" }, true)
    and overlayList:size() == 1 and overlayList[1].getItemType() == "My.Stump_R", "only the good one is drawn after a load")

-- Add-on API starting relationship: whole numbers 0-50 seeded into the saved
-- personality the command state reads first.
local warm = assert(setup.validate({ identity = { gender = "female", personality = "brave" },
    relationship = { trust = 30, bond = 12 } }))
local warmProfile = assert(setup.profile("sc-people-warm", false, "test.people", "warm", warm))
check(warmProfile.state.personality.trust == 30 and warmProfile.state.personality.bond == 12
    and warmProfile.state.personality.profile.archetype == "brave", "starting trust and bond keep the personality")
local trustOnly = assert(setup.validate({ identity = identity, relationship = { trust = 50 } }))
local trustProfile = assert(setup.profile("sc-people-trust", false, "test.people", "trust", trustOnly))
check(trustProfile.state.personality.trust == 50 and trustProfile.state.personality.bond == nil
    and trustProfile.state.personality.profile == nil, "trust alone needs no personality")
check(setup.profile("sc-people-none", false, "test.people", "none",
    assert(setup.validate({ identity = identity }))).state == nil, "no relationship and no personality adds no state")
invalid({ identity = identity, relationship = { trust = 51 } }, "relationship.trust")
invalid({ identity = identity, relationship = { bond = -1 } }, "relationship.bond")
invalid({ identity = identity, relationship = { trust = 2.5 } }, "relationship.trust")
invalid({ identity = identity, relationship = { trust = 5, morale = 5 } }, "relationship.morale")
invalid({ identity = identity, relationship = {} }, "relationship")
invalid({ identity = identity, relationship = 20 }, "relationship")

-- An add-on household member (Add-on API, 0.27.469): the same personality,
-- relationship, appearance and skills; items only when asked (their kit or
-- weapon replaces LF's role gear).
check(setup.startingPersonality(warm).trust == 30 and setup.startingPersonality(warm).profile.archetype == "brave",
    "a member's starting personality is a spawned person's")
check(setup.startingPersonality(assert(setup.validate({ identity = identity }))) == nil,
    "no relationship and no personality: none")
local member = assert(setup.validate({ identity = identity, appearance = { outfit = "Doctor" },
    skills = { Doctor = 3 }, kit = { "Base.Bandage" }, weapon = { type = "Base.Crowbar" } }))
local itemsBefore = #items
owner.primary = nil
check(setup.apply(owner, member, false) == true and #items == itemsBefore and owner.primary == nil,
    "without items: appearance and skills only")
check(setup.apply(owner, member, true) == true and #items == itemsBefore + 2
    and items[itemsBefore + 1].kind == "Base.Bandage" and owner.primary == items[itemsBefore + 2],
    "with items: the kit and the weapon in hand")
function owner:getOutfitName() return "Generic01" end
local applied, appliedField = setup.apply(owner, member, true)
check(applied == false and appliedField == "appearance.outfit", "a wrong outfit is reported with its field")
function owner:getOutfitName() return "Doctor" end

SC_TEST_REPORT = "PEOPLE_SETUP_PASS checks=" .. passed
