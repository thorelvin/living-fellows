-- SPDX-License-Identifier: MIT

local SC = LivingFellows
if not SC.Expedition then
    SC_TEST_LOCAL_CAPTURES = { ["SCExpedition.lua"] = "validRequest" }
    return
end

local Supply, Kinds, Integration = SC.SupplyCategories, SC.ExpeditionKinds, SC.ExpeditionIntegration
local world = INTEGRATION_TEST
local category = "fixture.herbs:herbs"
local limited = "fixture.herbs:limited"
assert(Supply.add {
    id = category, label = "Gather herbs", items = { "Base.Garlic", "Base.CarKey" },
    storage = "medical", maxQuantity = 16,
})
assert(Supply.add {
    id = limited, label = "Gather roots", items = { "Base.Plantain" }, maxQuantity = 3,
})

local validRequest = SC_TEST_CAPTURED_LOCALS.SCExpedition.validRequest
assert(validRequest({ category = category, quantity = 16 })
    and not validRequest({ category = category, quantity = 17 }), "registered Search quantity cap")
assert(validRequest({ category = limited, quantity = 3 })
    and not validRequest({ category = limited, quantity = 4 }), "category's own Search cap")
assert(validRequest({ category = "food", quantity = 8 })
    and not validRequest({ category = "food", quantity = 9 }), "stock Search quantity cap")
assert(not validRequest({ category = "fixture.herbs:missing", quantity = 1 })
    and not validRequest({ category = category, quantity = 1, focus = "anything" }))

local function reportFor(id, quantity)
    return Kinds.radioProgress({ scout = { kind = "search", phase = "searching",
        search = { request = { category = id, quantity = quantity }, acquisitions = {} },
    } }, nil, { worldHour = function() return 4 end, speech = function(_, words) return words end })
end

local report = reportFor(category, 16)
local function validHour(value) return value == 4 end
assert(report.supplyCategory == category and Kinds.validProgressReport(report, validHour),
    "named Search report lost its category or requested count")
assert(Kinds.copyProgressReport(report).supplyCategory == category)
local stockReport = reportFor("food", 8)
assert(stockReport.supplyCategory == nil and Kinds.validProgressReport(stockReport, validHour))
stockReport.requested = 9
assert(not Kinds.validProgressReport(stockReport, validHour), "ordinary Search report limit changed")

local garlic = world.item("exact-garlic", "food", "Base.Garlic")
garlic.fresh, garlic.certain = true, true
local key = world.item("exact-key", "crafting", "Base.CarKey")
key.certain = false
local unmatched = world.item("unmatched", "crafting", "Base.Pencil")
unmatched.certain = false
local worker = world.actor("test-worker", "Worker", { garlic, key, unmatched })
local fresh = world.storage("fresh-shelf", "fresh_food")
local medical = world.storage("medical-shelf", "medical")
local craft = world.storage("craft-shelf", "crafting")
SC.BaseWork.classifyItem = function(item) return item.category, item.certain end

local member = { id = worker.id, name = worker.name, actor = worker }
local function acquisition(item)
    return { id = item.id, itemType = item.fullType, memberId = worker.id }
end

local mission = {
    radioSession = "trip:named-search", homeBaseId = "camp:1",
    roster = { member }, leader = member,
    scout = { kind = "search", search = {
        request = { category = category, quantity = 16 },
        acquisitions = { acquisition(garlic), acquisition(key), acquisition(unmatched) },
    } },
}
local record = assert(Integration.copy(Integration.create(mission)), "restore named Search receipt")
assert(record.kind == nil and record.supplyCategory == category and record.requested == 16,
    "named supply attribution changed across exact delivery copy")
Integration.reset()

assert(select(2, Integration.update(record, worker)) == "expedition_supply_stored"
    and garlic.container == fresh.container, "named category overrode stock fresh-food delivery")
assert(select(2, Integration.update(record, worker)) == "expedition_supply_stored"
    and key.container == medical.container, "unclassified named item ignored configured storage")
assert(select(2, Integration.update(record, worker)) == "expedition_supply_stored"
    and unmatched.container == craft.container, "nonmatching item reached the named destination")

local kept = world.item("orphan-key", "crafting", "Base.CarKey")
kept.certain = false
local orphan = world.actor("orphan-worker", "Carrier", { kept })
local carrier = { id = orphan.id, name = orphan.name, actor = orphan }
local removed = {
    radioSession = "trip:missing-addon", homeBaseId = "camp:1",
    roster = { carrier }, leader = carrier,
    scout = { kind = "search", search = {
        request = { category = category, quantity = 16 },
        acquisitions = { { id = kept.id, itemType = kept.fullType, memberId = orphan.id } },
    } },
}
local orphanRecord = Integration.create(removed)
orphanRecord.supplyCategory = "fixture.herbs:removed"
local resumed = assert(Integration.copy(orphanRecord), "missing category lost exact cargo")
assert(select(2, Integration.update(resumed, orphan)) == "expedition_supply_stored"
    and kept.container == craft.container, "removed category did not fall back to stock sorting")
assert(world.moves == 4 and record.items[1].stored and resumed.items[1].stored)
assert(#worker.inventory.items == 0 and #orphan.inventory.items == 0)

SC_TEST_REPORT = "ADDED_SEARCH_TRIP_PASS request_cap=16 report=1 exact_deposits=4"
