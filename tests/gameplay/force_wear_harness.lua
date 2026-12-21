-- SPDX-License-Identifier: MIT
local SC, f = LivingFellows, LivingFellows.TestFixture
local check = f.check
local safe = { snapshot = { threats = {}, threatCount = 0, immediateCount = 0, pressure = 0 } }
local visual, commits
local perActorCommands = {}
SC.Commands.peek = function(actor) return perActorCommands[actor] end
function getSpecificPlayer(index) if index == 0 then return f.player end end
function f.player:DistTo(actor)
    return math.abs(self:getX() - actor:getX()) + math.abs(self:getY() - actor:getY())
end
SC.NativeActions = {
    visualStatus = function(_, action) return visual, action end,
    visualToken = function() return "force-wear-fixture" end,
    clearVisual = function() visual = "none" end,
    cancelVisual = function() visual = "cancelled" return true end,
    stopDirect = function(actor) actor.moving = false return true end,
}
SC.NativeVisualActions = {
    commitClothingVisual = function(actor, _, item)
        commits = commits + 1
        actor:setWornItem(item:getBodyLocation() or item:canBeEquipped(), item)
        return true
    end,
}

local function pressWear(item)
    local context = { options = {} }
    function context:addOption(name, target, callback, ...)
        self.options[#self.options + 1] = { name = name, target = target,
            callback = callback, args = { ... } }
    end
    SC.UIBridge.fillInventoryContextMenu(0, context, { item })
    local option = context.options[1]
    check(#context.options == 1 and option.target == item and string.find(option.name, "Wear on", 1, true),
        "the live menu callback targets the exact companion wearable")
    option.callback(option.target, unpack(option.args))
end

local function gear(kind, label, strong)
    if kind == "clothing" then
        return f.item("Test." .. label, "Clothing", { bodyLocation = "Torso1",
            condition = strong and 10 or 5, biteDefense = strong and 40 or 0 })
    end
    local bag = f.item("Test." .. label, "Container", { nestedInventory = f.inventory(),
        equipLocation = "Back", bagCapacity = strong and 20 or 5, weightReduction = strong and 75 or 20 })
    function bag:getBodyLocation() return nil end
    return bag
end

local function test(kind, pending)
    local id = "force-wear-" .. kind .. (pending and "-pending" or "-idle")
    local selected = gear(kind, "PlayerChoice", false)
    local upgrade = gear(kind, "ScavengedUpgrade", true)
    local slot = selected:getBodyLocation() or selected:canBeEquipped()
    local subject = f.actor(id, f.player.square.x + 1, f.player.square.y,
        { inventory = f.inventory({ selected }) })
    f.registry[id] = { id = id, actor = subject, recruited = true }
    subject.modData.SC_Order, subject.modData.SC_Scavenge = "follow", true
    local clothingConflict = pending and kind == "clothing"
    if clothingConflict then
        upgrade.bodyLocation = "Torso2"
        subject.exclusiveLocations = { ["Torso1:Torso2"] = true }
    else
        subject:setWornItem(slot, selected)
    end
    perActorCommands[subject] = { recruited = true, scavenge = true, order = "follow", commandSerial = 1 }
    local stock = f.containerObject(subject.square, { upgrade })
    visual, commits = "none", 0
    if not pending then pressWear(selected) end
    if pending then visual = "active" end
    for _ = 1, 20 do
        f.clock = f.clock + 100
        SC.Encounter.tryScavenge(subject, nil, safe)
        if SC.Encounter.peek(subject).task and SC.Encounter.peek(subject).task.phase == "animate" then
            visual = "completed"
        end
        if subject.inventory:contains(upgrade) then break end
    end
    if pending then
        check(subject.inventory:contains(upgrade) and not stock:contains(upgrade),
            kind .. " positive control picks up the genuine upgrade before the player acts")
        SC.Encounter.reset(subject)
        visual = "active"
        check(SC.Logistics.update(subject, nil, safe)
                and subject.lastIntent.action == "wear_clothing" and subject.lastIntent.item == upgrade,
            kind .. " automatic Wear is pending before the player acts")
        pressWear(selected)
        visual = "completed"
    else
        check(stock:contains(upgrade) and not subject.inventory:contains(upgrade),
            kind .. " scavenge leaves an upgrade that would displace the manual choice")
    end
    check(subject:getWornItem(slot) == selected and selected:getModData().SC_ManualWearFor == id,
        kind .. " context-menu Wear applies the exact item immediately and remembers the player decision")
    SC.Logistics.update(subject, nil, safe)
    check(subject:getWornItem(slot) == selected and commits == 0
            and SC.ActionSupervisor.reservationCount(subject) == 0,
        kind .. " manual choice survives the " .. (pending and "pending" or "automatic") .. " scavenged upgrade")
    if pending then
        check(subject.inventory:contains(upgrade) and subject.inventory:contains(selected),
            kind .. " pending Wear cancellation preserves the exact owned items")
        pressWear(upgrade)
        local upgradeSlot = upgrade:getBodyLocation() or upgrade:canBeEquipped()
        check(subject:getWornItem(upgradeSlot) == upgrade and not subject:isEquippedClothing(selected)
                and upgrade:getModData().SC_ManualWearFor == id and commits == 0,
            kind .. " a second explicit Wear can override the first manual choice")
    end
    SC.Logistics.reset(subject)
    SC.Encounter.reset(subject)
    SC.ActionSupervisor.releaseActor(subject)
    f.registry[id], subject.dead, perActorCommands[subject] = nil, true, nil
    local objects = subject.square.objects
    table.remove(objects, #objects)
end

for _, kind in ipairs({ "clothing", "bag" }) do
    test(kind, false)
    test(kind, true)
end
local selected, upgrade = gear("bag", "CampChoice", false), gear("bag", "CampUpgrade", true)
local subject = f.actor("force-wear-camp-pending", f.player.square.x + 1, f.player.square.y,
    { inventory = f.inventory({ selected, upgrade }) })
f.registry[subject.id] = { id = subject.id, actor = subject, recruited = true }
perActorCommands[subject] = { recruited = true, order = "stay" }
subject:setWornItem("Back", selected)
SC.BaseLife.isInside = function(actor) return actor == subject end
SC.BaseLife.active = function() return { id = "force-wear-camp" } end
SC.BaseLife.storageRows = function() return {} end
local expedition = { key = "force-wear-camp", atCamp = true, expedition = true,
    cargoRaw = 55, haulRequired = false }
visual, commits = "active", 0
check(SC.Logistics.prepareLoadout(subject, expedition, safe)
        and subject.lastIntent.action == "wear_clothing" and subject.lastIntent.item == upgrade,
    "camp preparation starts an optional bag upgrade")
pressWear(selected)
visual = "completed"
local handled, reason, ready, assessment = SC.Logistics.prepareLoadout(subject, expedition, safe)
check(handled and not ready and reason == "manual_wear_protected" and assessment.stage == "assessing",
    "cancelling the optional bag upgrade returns expedition preparation to assessment")
for _ = 1, 8 do
    f.clock = f.clock + 500
    handled, reason, ready, assessment = SC.Logistics.prepareLoadout(subject, expedition, safe)
    if ready or assessment.stage == "blocked" then break end
end
check(ready and subject:getWornItem("Back") == selected and commits == 0
        and SC.ActionSupervisor.reservationCount(subject) == 0,
    "expedition preparation finishes with the player's bag and no abandoned reservation")
SC_TEST_REPORT = "FORCE_WEAR_SCAVENGE_PASS checks=" .. f.checks()
