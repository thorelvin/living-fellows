-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local sections = SC.SaveSections
local checks = 0
local function check(ok, message)
    checks = checks + 1
    assert(ok, "save sections check " .. checks .. ": " .. message)
end

local expected = {
    { "FirstMeeting", "firstMeeting", 3, 32, "first-meeting", true },
    { "Factions", "factions", 33, 131072, "factions", false },
    { "Oddballs", "oddballs", 6, 1024, "oddballs", true },
    { "FactionWorld", "factionWorld", 8, 81920, "faction-world", false },
    { "BaseLife", "baseLife", 24, 65536, "base-life", false },
    { "InfectionCrisis", "infectionCrisis", 10, 16384, "infection-crisis", false },
    { "Community", "community", 10, 32768, "community", false },
    { "Diary", "diaries", 10, 16384, "diary", false },
    { "Trade", "tradeRecovery", 14, 16384, "trade-recovery", false },
    { "CompanionExchange", "companionExchange", 5, 131072, "companion-exchange", true },
    { "ViewSession", "viewSlot", 2, 16, "companion-view", false },
    { "ExpeditionNotes", "expeditionNotes", 7, 32768, "expedition-notes", true },
    { "Expedition", "expedition", 12, 32768, "expedition", false },
    { "TaxiBooking", "taxiBooking", 4, 32, "taxi-booking", true },
    { "TaxiCab", "taxiCab", 4, 32, "taxi-cab", true },
    { "TaxiFares", "taxiFares", 8, 2048, "taxi-fares", true },
    { "TaxiService", "taxiService", 6, 128, "taxi-service", true },
    { "TraderVisits", "traderVisits", 20, 32768, "trader-visits", true },
    { "PickupService", "pickup", 14, 8192, "camp-pickup", true },
    { "BaseWatch", "baseWatch", 3, 32, "base-watch", false },
    { "FieldWork", "fieldWork", 9, 4096, "field-work", false },
    { "CompanionLife", "companionLife", 2, 8, "companion-life", true },
    { "People", "people", 9, 8192, "people", true },
    { "PlaceProtection", "doorProtection", 6, 40960, "door-protection", true },
    { "AddonGroups", "addonGroups", 3, 2048, "addon-groups", true },
}

local pending = sections.definitions()
check(#pending == #expected, "all known sections exist before their owners load")
for index, row in ipairs(expected) do
    local ownerKey, field, depth, entries, diagnostic, reset = unpack(row)
    local definition = pending[index]
    check(definition.ownerKey == ownerKey and definition.field == field and definition.owner == nil,
        "section order and missing owner " .. field)
    check(definition.depth == depth and definition.entries == entries,
        "copy budgets before owner is loaded " .. field)
    check(definition.diagnostic == diagnostic and definition.resetWhenAbsent == reset,
        "diagnostic and missing-field policy " .. field)

    local calls = 0
    local owner = { restore = function(value)
        check(value == nil, "missing fields reset using nil")
        calls = calls + 1
    end }
    SC[ownerKey] = owner
    sections.publish(ownerKey, owner)
    local published = owner.saveSection
    check(published and published.field == field and published.diagnostic == diagnostic,
        "owner publishes the canonical descriptor " .. field)
    local bound = sections.definitions()[index]
    check(bound.owner == owner, "current owner is resolved " .. field)
    sections.resetAbsent(bound)
    check(calls == (reset and 1 or 0), "absent field follows its declared reset policy " .. field)
end

SC.InfectionCrisis.documentBudget = function() return 20123.9 end
check(sections.definitions()[6].entries == 21147, "current infection copy budget includes the existing margin")
SC.InfectionCrisis.documentBudget = function() return math.huge end
check(sections.definitions()[6].entries == 16384, "invalid dynamic entry budget falls back to baseline")

SC.TaxiBooking = {}
SC.FirstMeeting = {}
local current = sections.definitions()
check(pcall(sections.resetAbsent, current[14]), "taxi adapter may omit the reset method")
check(not pcall(sections.resetAbsent, current[1]), "mandatory absent reset retains its failure contract")

local oldTrader = current[18].owner
local oldTraderResets = 0
oldTrader.restore = function() oldTraderResets = oldTraderResets + 1 end
SC.TraderVisits = {}
sections.resetAbsent(current[18])
check(oldTraderResets == 1, "trader uses the owner captured by this restore")
local currentPickupResets = 0
SC.PickupService = { restore = function() currentPickupResets = currentPickupResets + 1 end }
sections.resetAbsent(current[19])
check(currentPickupResets == 1, "pickup resolves the current owner when resetting")

current[1].depth, current[2] = -1, nil
local fresh = sections.definitions()
check(#fresh == #expected and fresh[1].depth == 3 and fresh[2].field == "factions",
    "temporary save selections cannot modify later snapshots")

SC_TEST_REPORT = "SAVE_SECTIONS_PASS checks=" .. checks

