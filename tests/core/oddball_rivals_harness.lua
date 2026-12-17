-- SPDX-License-Identifier: MIT
local SC = LivingFellows
ItemBodyLocation = { BACK = {}, EYES = {} }
local blockCostumeTransfer = false
local function actor(id, x)
    return { id = id, x = x, y = 0, z = 0, inv = { items = {} }, worn = {} }
end
local pest, bolt, player, fellow = actor("pest", 0), actor("bolt", 10),
    actor("player", 1), actor("fellow", 2)
local groups = {
    pestGroup = { id = "pestGroup", standing = "Wary",
        lifecycle = "settled", members = { { actorId = "pest", alive = true } },
        oddball = { id = "doctor_pest", stage = "feud",
            rivalGroupId = "boltGroup" } },
    boltGroup = { id = "boltGroup", standing = "Wary",
        lifecycle = "settled", members = { { actorId = "bolt", alive = true } },
        oddball = { id = "bluegrass_bolt", stage = "feud",
            rivalGroupId = "pestGroup" } },
}
local actors = { pest = pest, bolt = bolt, fellow = fellow }
SC.Registry = {
    byId = function(id)
        return actors[id] and { actor = actors[id],
            recruited = id == "fellow" } or nil
    end,
    living = function() return { fellow } end,
}
SC.Commands = { peek = function(actor)
    return actor == fellow and { personalityProfile = {
        archetype = "caring", compassion = 90 } } or nil
end }
SC.Factions = {
    group = function(id) return groups[id] end,
    forceStanding = function(id, standing)
        groups[id].standing = standing
        return true
    end,
}
SC.GameplayUtil = {
    nowMs = function() return 1000 end,
    isValidActor = function(value) return value ~= nil end,
    idOf = function(value) return value.id end,
    position = function(value) return value.x, value.y, value.z end,
    distance = function(a, b) return math.abs(a.x - b.x) end,
    canSee = function() return true end,
    say = function(value, line) value.lastLine = line return true end,
    inventory = function(value) return value.inv end,
    inventoryItemsDeep = function(inv) return inv.items end,
    itemType = function(item) return item.kind end,
    modData = function(item)
        item.data = item.data or {}
        return item.data
    end,
    addItem = function(inv, kind)
        local item = { kind = kind, container = inv }
        inv.items[#inv.items + 1] = item
        return item
    end,
    call = function(value, method, slot, item)
        if method == "isAsleep" then return false, true end
        if method == "getContainer" then return value.container, true end
        if method == "setName" then value.name = slot end
        if method == "getWornItem" or method == "setWornItem" then
            if slot ~= ItemBodyLocation.BACK and slot ~= ItemBodyLocation.EYES then return nil, false end
            if method == "getWornItem" then return value.worn[slot], true end
            value.worn[slot] = item
        end
        return true, true
    end,
    inventoryContains = function(container, item)
        return item.container == container
    end,
    transferItemVerified = function(source, destination, item)
        if blockCostumeTransfer then return false, "destination_rejected" end
        for index, existing in ipairs(source.items) do
            if existing == item then
                table.remove(source.items, index)
                destination.items[#destination.items + 1] = item
                item.container = destination
                return true
            end
        end
        return false
    end,
}
local Rivals = SC.OddballRivals
assert(Rivals.onSpawn(groups.pestGroup, pest))
assert(Rivals.onSpawn(groups.boltGroup, bolt))
local sprayer, aviators = pest.inv.items[1], bolt.inv.items[1]
assert(sprayer.kind == "Base.KnapsackSprayer" and pest.worn[ItemBodyLocation.BACK] == sprayer,
    "Doctor Pest wears the exact sprayer in the native back slot")
assert(aviators.kind == "Base.Glasses_Aviators" and bolt.worn[ItemBodyLocation.EYES] == aviators,
    "Bluegrass Bolt wears the exact aviators in the native eyes slot")

local pestStory = groups.pestGroup.oddball
pestStory.costumeSlotVerified = nil
pest.worn[ItemBodyLocation.BACK] = nil
local beforeRepair = #pest.inv.items
Rivals.storyRules.upgrade(pestStory, groups.pestGroup)
assert(groups.pestGroup.members[1].oddballScenePending, "legacy scenes queue costume repair")
assert(Rivals.onSpawn(groups.pestGroup, pest) and #pest.inv.items == beforeRepair
    and pest.worn[ItemBodyLocation.BACK] == sprayer,
    "legacy repair wears the existing sprayer without duplicating the clipping")
assert(Rivals.action(groups.pestGroup, "ask_clipping", player))
assert(#player.inv.items == 1 and player.inv.items[1].data.lfRivalClipping)
assert(Rivals.action(groups.pestGroup, "take_side", player))
local intent = Rivals.intentFor(pest, player, {}, groups.pestGroup)
assert(intent.mode == "hostile" and intent.humanThreat.actor == bolt)
assert(Rivals.action(groups.pestGroup, "show_clipping", player))
assert(groups.pestGroup.oddball.stage == "mediated"
    and groups.boltGroup.oddball.stage == "mediated")
assert(groups.pestGroup.standing == "Trusted"
    and groups.boltGroup.standing == "Trusted")
assert(Rivals.canRecruit(groups.pestGroup))
blockCostumeTransfer = true
assert(not Rivals.action(groups.pestGroup, "claim_gear", player)
    and pest.worn[ItemBodyLocation.BACK] == sprayer and sprayer.container == pest.inv,
    "failed claim restores the still-owned sprayer")
blockCostumeTransfer = false
local spareSprayer = SC.GameplayUtil.addItem(pest.inv, "Base.KnapsackSprayer")
table.remove(pest.inv.items)
table.insert(pest.inv.items, 1, spareSprayer)
assert(Rivals.action(groups.pestGroup, "claim_gear", player),
    "claiming the worn sprayer succeeds even with a spare earlier in inventory")
assert(player.inv.items[2] == sprayer and pest.worn[ItemBodyLocation.BACK] == nil
    and spareSprayer.container == pest.inv,
    "claiming the sprayer clears the native back slot")
local replacement = SC.GameplayUtil.addItem(bolt.inv, "Base.Glasses_SafetyGoggles")
bolt.worn[ItemBodyLocation.EYES] = replacement
groups.boltGroup.oddball.costumeSlotVerified = nil
assert(Rivals.onSpawn(groups.boltGroup, bolt) and bolt.worn[ItemBodyLocation.EYES] == replacement,
    "legacy costume repair preserves replacement eyewear")
local previousPlayerX = player.x
player.x = bolt.x
assert(Rivals.action(groups.boltGroup, "claim_gear", player)
    and player.inv.items[3] == aviators and bolt.worn[ItemBodyLocation.EYES] == replacement,
    "claiming unworn aviators preserves replacement eyewear")
player.x = previousPlayerX
local pestStockAfterClaim = #pest.inv.items
pestStory.costumeSlotVerified = nil
groups.pestGroup.members[1].oddballScenePending = nil
Rivals.storyRules.upgrade(pestStory, groups.pestGroup)
assert(not groups.pestGroup.members[1].oddballScenePending
    and Rivals.onSpawn(groups.pestGroup, pest) and #pest.inv.items == pestStockAfterClaim,
    "claimed legacy gear does not get issued again")
groups.pestGroup.oddball.stage = "feud"
groups.boltGroup.oddball.stage = "feud"
assert(Rivals.action(groups.pestGroup, "mediate_caring", player))
assert(fellow.lastLine:find("enough dead", 1, true))
print("Rivals PASS: separate factions, real hostility, clipping and caring mediation")
