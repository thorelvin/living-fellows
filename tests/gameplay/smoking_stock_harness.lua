-- SPDX-License-Identifier: MIT
local SC, f = LivingFellows, LivingFellows.TestFixture
local logistics, base, U = SC.Logistics, SC.BaseLife, SC.GameplayUtil
local function check(value, message) f.check(value, "smoking stock: " .. message) end

SC.Habits = { smokingProfile = function(actor) return actor.fixtureSmoke end }
local function supply(kind, uses, options)
    options = options or {}
    options.currentUses, options.weight = uses, 0.05
    return f.item("Base." .. kind, kind == "CigaretteSingle" and "Food" or "Item", options)
end
local function actor(id, profile, x)
    local value = f.actor(id, x or 20, 20, {})
    value.fixtureSmoke = profile
    f.registry[value.id] = value
    return value
end
local function choose(value, item, projection, commands, storage)
    return logistics.lootChoice(value, item, nil, projection, commands or {}, storage, true, nil, nil, true)
end
local smoker = actor("smoking-stock", "smoker")
local pocket = f.inventory()
smoker.inventory:AddItem(f.item("Base.Bag_Schoolbag", "Container", { nestedInventory = pocket }))
local pack, lighter = supply("CigarettePack", 4), supply("Lighter", 2)
local empty, protected = supply("Matches", 0), supply("CigaretteSingle", nil, { favorite = true })
smoker.inventory:AddItem(protected)
smoker.inventory:AddItem(empty)
pocket:AddItem(pack)
pocket:AddItem(lighter)
local tobacco, fire = logistics.smokingSupplies(smoker)
check(tobacco == pack and fire == lighter, "nested exact nonempty supplies beat favorite tobacco and empty matches")
local smokerAudit = logistics.audit(smoker)
check((smokerAudit.counts.food or 0) == 0, "tobacco never pads food reserve")
local extra = supply("CigaretteSingle")
smoker.inventory:AddItem(extra)
local surplus = logistics.selectSurplus(smoker, logistics.audit(smoker), function(item)
    return item == empty
end)
check(surplus and surplus.item == extra, "usable kit retained, excess tobacco remains surplus")

local collector = actor("smoking-projection", "social")
local projection = logistics.lootProjection(collector, logistics.audit(collector))
for i = 1, 4 do
    local row = choose(collector, supply("CigaretteSingle"), projection)
    check(row and row.band == 1 and row.score == logistics.TIER.marginal, "loose supply remains marginal at " .. i)
    logistics.projectLoot(projection, row)
end
check(not choose(collector, supply("CigaretteSingle"), projection), "fifth loose cigarette rejected in the same projected batch")
check(not choose(collector, supply("CigarettePack", 10), projection), "full loose reserve does not also take a pack")
local ignition = choose(collector, supply("Matches", 4), projection)
check(ignition ~= nil, "one nonempty igniter passes")
logistics.projectLoot(projection, ignition)
check(not choose(collector, supply("Lighter", 2), projection), "second igniter fails the same batch cap")
local former = actor("former-stock", "former")
check(not choose(former, supply("CigaretteSingle"), logistics.lootProjection(former, logistics.audit(former))),
    "former smoker does not stock up during ordinary loot")
local nonsmoker = actor("no-smoke", nil)
check(not choose(nonsmoker, supply("Lighter", 2), logistics.lootProjection(nonsmoker, logistics.audit(nonsmoker))),
    "uninterested companion ignores ignition stock")
local fresh = actor("smoking-field", "smoker")
local emptyProjection = logistics.lootProjection(fresh, logistics.audit(fresh))
check(not choose(fresh, supply("CigaretteSingle"), emptyProjection, { scavengeRequestedCategory = "food" }),
    "an explicit food request does not pick tobacco")
check(not choose(fresh, supply("Matches", 0), emptyProjection), "empty field matches are refused")
check(not choose(fresh, supply("CigaretteSingle", nil, { favorite = true }), emptyProjection),
    "favorite field supply is refused")

check(base.create(f.makeSquare(20, 20, 0), "Supply Test"), "registered camp")
local contents = {}
for i = 1, 18 do contents[i] = f.item("Base.Pencil", "Item") end
local exact = supply("CigaretteSingle")
contents[#contents + 1] = exact
local container, object = f.containerObject(f.makeSquare(21, 20, 0), contents)
function object:getObjectIndex()
    for index, candidate in ipairs(self.square.objects) do
        if candidate == self then return index - 1 end
    end
    return -1
end
function container:getCountType(fullType)
    local count = 0
    for _, item in ipairs(self.items) do if item:getFullType() == fullType then count = count + 1 end end
    return count
end
local okay, storage = base.registerStorage(object, "general")
check(okay and storage, "marked actual adjacent shelf")
local oldNav = SC.Navigation.requestAny
SC.Navigation.requestAny = function() error("habit should never issue a route") end
local candidate, cursor, status = logistics.findHabitSupply(former, "tobacco")
check(not candidate and cursor and status == "searching", "bounded inventory cursor does not scan the far item on first pass")
candidate, cursor, status = logistics.findHabitSupply(former, "tobacco", cursor)
check(candidate and candidate.item == exact and candidate.storage == storage
    and candidate.container == container and status == "ready", "former can withdraw exact adjacent supply when explicitly prompted")
check(logistics.validateHabitSupply(former, candidate), "exact initial candidate validates")
check(base.setReserve(storage.id, "Base.CigaretteSingle", 1), "set exact live reserve")
check(not logistics.validateHabitSupply(former, candidate), "reserve recheck rejects taking the last protected unit")
local moved, reason = SC.BaseWork.withdrawFromStorage(actor("too-far", "smoker", 24), {},
    storage, container, exact, { noApproach = true })
check(not moved and reason, "storage helper refuses a changed approach without issuing a route")
local beverage = f.item("Base.BeerBottle", "Item")
container:AddItem(beverage)
local selected, page, beverageStatus = logistics.findHabitSupply(nonsmoker, "beverage", nil, function(item, row)
    return item == beverage and row == storage
end)
check(not selected and page and beverageStatus == "searching", "generic beverage predicate observes same per-pulse budget")
selected, page, beverageStatus = logistics.findHabitSupply(nonsmoker, "beverage", page, function(item, row)
    return item == beverage and row == storage
end)
check(selected and selected.item == beverage and beverageStatus == "ready", "opt-in beverage predicate can select exact registered item")
local function findIgniter()
    local row, nextPage, result
    for _ = 1, 8 do
        row, nextPage, result = logistics.findHabitSupply(former, "igniter", nextPage)
        if result ~= "searching" then return row, result end
    end
    error("igniter fixture did not finish its bounded pages")
end
local first = supply("Lighter", 3)
local favoriteFire = supply("Lighter", 1, { favorite = true })
container:AddItem(first)
container:AddItem(favoriteFire)
container:AddItem(supply("Matches", 0))
for i = 1, 16 do container:AddItem(f.item("Base.Pencil", "Item")) end
local nearby, nearbyObject = f.containerObject(f.makeSquare(20, 21, 0), { supply("Matches", 2) })
nearbyObject.getObjectIndex = object.getObjectIndex
nearby.getCountType = container.getCountType
check(base.registerStorage(nearbyObject, "general"), "second adjacent storage is marked")
check(select(2, findIgniter()) == "missing",
    "a lone igniter stays in its marked container despite empty, favorite or separately stored igniters")
local spare = supply("Matches", 4)
container:AddItem(spare)
local fireCandidate, fireStatus = findIgniter()
check(fireCandidate and fireCandidate.item == first and fireCandidate.spare == spare
        and fireStatus == "ready",
    "a second exact igniter in a later page admits withdrawal from the same container")
check(logistics.validateHabitSupply(former, fireCandidate), "the two exact usable handles validate")
spare.currentUses = 0
check(not logistics.validateHabitSupply(former, fireCandidate), "using up the spare before commit blocks withdrawal")
spare.currentUses = 4
container:Remove(spare)
nearby:AddItem(spare)
check(not logistics.validateHabitSupply(former, fireCandidate), "moving the exact spare before commit blocks withdrawal")
local otherLighter = supply("Lighter", 2)
container:AddItem(otherLighter)
container:Remove(favoriteFire)
fireCandidate = findIgniter()
check(fireCandidate and fireCandidate.item == first and fireCandidate.spare == otherLighter,
    "two distinct items of the same igniter type count when both are unreserved")
check(base.setReserve(storage.id, "Base.Lighter", 1), "set a reserve on one of two lighters")
check(not logistics.validateHabitSupply(former, fireCandidate)
        and select(2, findIgniter()) == "ready",
    "the reserve invalidates the original pair and allows the alternative shelf with two matches")
local alternative = findIgniter()
check(alternative and alternative.container == nearby, "a same-type reserve cannot be double-counted as a spare")
check(SC.BaseWork.cancelHabitWithdrawal(former, {}, "fixture_cancel"), "idle transfer state cancels idempotently")
SC.Navigation.requestAny = oldNav
SC_TEST_REPORT = "Smoking stock: exact carried kit, projected limits, bounded source, live reserve and direct-only withdrawal"
