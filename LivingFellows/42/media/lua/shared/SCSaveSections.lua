-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows
if SC.SaveSections then return SC.SaveSections end

local SaveSections = {}
SC.SaveSections = SaveSections

-- The envelope must preserve opaque sections even when their restore adapter
-- is missing. The catalog retains their ordered keys and limits independently
-- of adapter readiness. Loaded owners publish the same descriptors.
local function infectionEntries(owner)
    local derived = type(owner) == "table" and type(owner.documentBudget) == "function"
        and tonumber(owner.documentBudget()) or nil
    if derived == nil or derived ~= derived or derived <= 0 or derived == math.huge then
        return 16384
    end
    return math.max(16384, math.floor(derived) + 1024)
end

local catalog = {
    { ownerKey = "FirstMeeting", field = "firstMeeting", depth = 3, entries = 32,
        diagnostic = "first-meeting", resetWhenAbsent = true },
    -- A sleeping member keeps their whole inventory here, and every bag inside
    -- a bag adds two levels. One below the document limit in SCPersistence.
    { ownerKey = "Factions", field = "factions", depth = 33, entries = 131072,
        diagnostic = "factions" },
    { ownerKey = "Oddballs", field = "oddballs", depth = 6, entries = 1024,
        diagnostic = "oddballs", resetWhenAbsent = true, optionalResetMethod = true },
    { ownerKey = "FactionWorld", field = "factionWorld", depth = 8, entries = 81920,
        diagnostic = "faction-world" },
    { ownerKey = "BaseLife", field = "baseLife", depth = 24, entries = 65536,
        diagnostic = "base-life" },
    { ownerKey = "InfectionCrisis", field = "infectionCrisis", depth = 10, entries = infectionEntries,
        diagnostic = "infection-crisis" },
    { ownerKey = "Community", field = "community", depth = 10, entries = 32768,
        diagnostic = "community" },
    { ownerKey = "Diary", field = "diaries", depth = 10, entries = 16384,
        diagnostic = "diary" },
    { ownerKey = "Trade", field = "tradeRecovery", depth = 14, entries = 16384,
        diagnostic = "trade-recovery" },
    -- 16 receipt books with up to 80 rows of 20 items each way and
    -- room for the recovery IDs of every item in a pending exchange.
    { ownerKey = "CompanionExchange", field = "companionExchange", depth = 5, entries = 131072,
        diagnostic = "companion-exchange", resetWhenAbsent = true },
    { ownerKey = "ViewSession", field = "viewSlot", depth = 2, entries = 16,
        diagnostic = "companion-view" },
    -- The journal must be available before an expedition replays its report.
    { ownerKey = "ExpeditionNotes", field = "expeditionNotes", depth = 7, entries = 32768,
        diagnostic = "expedition-notes", resetWhenAbsent = true },
    { ownerKey = "Expedition", field = "expedition", depth = 12, entries = 32768,
        diagnostic = "expedition" },
    { ownerKey = "TaxiBooking", field = "taxiBooking", depth = 4, entries = 32,
        diagnostic = "taxi-booking", resetWhenAbsent = true, optionalResetMethod = true },
    { ownerKey = "TaxiCab", field = "taxiCab", depth = 4, entries = 32,
        diagnostic = "taxi-cab", resetWhenAbsent = true, optionalResetMethod = true },
    { ownerKey = "TaxiFares", field = "taxiFares", depth = 8, entries = 2048,
        diagnostic = "taxi-fares", resetWhenAbsent = true, optionalResetMethod = true },
    { ownerKey = "TaxiService", field = "taxiService", depth = 6, entries = 128,
        diagnostic = "taxi-service", resetWhenAbsent = true, optionalResetMethod = true },
    { ownerKey = "TraderVisits", field = "traderVisits", depth = 20, entries = 32768,
        diagnostic = "trader-visits", resetWhenAbsent = true, snapshotForReset = true },
    { ownerKey = "PickupService", field = "pickup", depth = 14, entries = 8192,
        diagnostic = "camp-pickup", resetWhenAbsent = true },
    { ownerKey = "BaseWatch", field = "baseWatch", depth = 3, entries = 32,
        diagnostic = "base-watch" },
    { ownerKey = "FieldWork", field = "fieldWork", depth = 9, entries = 4096,
        diagnostic = "field-work" },
    { ownerKey = "CompanionLife", field = "companionLife", depth = 2, entries = 8,
        diagnostic = "companion-life", resetWhenAbsent = true },
    { ownerKey = "People", field = "people", depth = 9, entries = 8192,
        diagnostic = "people", resetWhenAbsent = true },
    -- An add-on's protected buildings (lf.places.protect).
    { ownerKey = "PlaceProtection", field = "doorProtection", depth = 6, entries = 40960,
        diagnostic = "door-protection", resetWhenAbsent = true },
    -- Which add-on groups have appeared (lf.groups.define).
    { ownerKey = "AddonGroups", field = "addonGroups", depth = 3, entries = 1024,
        diagnostic = "addon-groups", resetWhenAbsent = true },
}

local byOwner = {}
for _, descriptor in ipairs(catalog) do byOwner[descriptor.ownerKey] = descriptor end

function SaveSections.publish(ownerKey, owner)
    owner.saveSection = assert(byOwner[ownerKey], "unknown save section owner " .. ownerKey)
end

function SaveSections.definitions()
    local definitions = {}
    for index, descriptor in ipairs(catalog) do
        local owner = SC[descriptor.ownerKey]
        local section = type(owner) == "table" and owner.saveSection or descriptor
        local entries = section.entries
        if type(entries) == "function" then entries = entries(owner) end
        definitions[index] = {
            field = section.field, owner = owner, depth = section.depth, entries = entries,
            diagnostic = section.diagnostic, resetWhenAbsent = section.resetWhenAbsent == true,
            optionalResetMethod = section.optionalResetMethod, snapshotForReset = section.snapshotForReset,
            ownerKey = descriptor.ownerKey,
        }
    end
    return definitions
end

function SaveSections.resetAbsent(definition)
    if not definition.resetWhenAbsent then return end
    local owner = definition.owner
    if not definition.snapshotForReset then owner = SC[definition.ownerKey] end
    if owner and (not definition.optionalResetMethod or type(owner.restore) == "function") then
        owner.restore(nil)
    end
end

return SaveSections
