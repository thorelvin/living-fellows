-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local factions, oddballs, host = SC.Factions, SC.Oddballs, SC.ApiHost
local utility = SC.GameplayUtil
local day = 12
local clock = { getWorldAgeHours = function() return day * 24 end }
function getGameTime() return clock end

local tile = { x = 100, y = 100, z = 0 }
function tile:getX() return self.x end
function tile:getY() return self.y end
function tile:getZ() return self.z end
utility.gridSquare = function() return tile end
utility.isClearActorSpawnSquare = function(square) return square == tile end

local function createFolk(kind)
    local point = { x = tile.x, y = tile.y, z = tile.z }
    local group, reason = factions.createOddballGroup({
        kind = "resident", room = "garage", spawn = point,
        house = { id = "house-" .. kind, anchor = point, interior = { point }, openings = {},
            bounds = { x1 = 100, y1 = 100, x2 = 102, y2 = 102, z = 0 } },
    }, {
        id = kind, name = "Meeting fixture", archetype = "oddball_resident",
        identity = { forename = "June", surname = "Vale", gender = "female", outfit = "Farmer" },
    })
    return assert(group, reason)
end

local delivery
local tasks = {
    lowestStockPriority = function() return 2 end,
    register = function(name, _, _, callback, options)
        assert(name == "api.events" and options.lane == "background")
        delivery = callback
    end,
    unregister = function() delivery = nil end,
}
host.startRuntime(tasks)
local function listen(id)
    return assert(SC.API.addon { id = id, name = id, version = "1.0", api = "1.2" })
end

local first = listen("fixture.first")
local second = listen("fixture.second")
local seen, altered = {}, {}
assert(first.events.on("folk.met", function(event)
    altered[#altered + 1] = event.folk
    event.folk = "listener mutation"
end))
assert(second.events.on("folk.met", function(event)
    for key in pairs(event) do assert(key == "folk", "Folk meeting exposed an internal field") end
    seen[#seen + 1] = event.folk
end))
assert(host.seal())
SC.State = { active = true }

local stock = createFolk("seer_aunt_velma_crisp")
local addon = createFolk("example.people:tinker")
local refused = createFolk("preacher_judgment")
refused.lifecycle = "departed"
local met, reason = oddballs.markMet(refused, "faction")
assert(met == false and reason == "faction_unavailable" and refused.discovered == false,
    "a refused faction contact must keep its reason and discovery state")
refused.lifecycle = "settled"
assert(oddballs.markMet(refused, "unknown") == false and refused.discovered == false)

assert(oddballs.markMet(stock, "direct") and stock.discovered == true)
assert(stock.lastInteractionDay == day)
assert(oddballs.markMet(addon, "faction") and addon.discovered == true)
day = day + 1
assert(oddballs.markMet(addon, "faction") and addon.lastInteractionDay == day,
    "repeat faction contact must continue to refresh its interaction day")
assert(oddballs.markMet(stock, "direct"))
assert(#seen == 0 and #altered == 0, "Folk meeting handlers must run in the queued background slice")
assert(delivery)
delivery(0, 3)
assert(#seen == 2 and #altered == 2, "one event per first group discovery")
assert(seen[1] == "builtin" and seen[2] == "example.people:tinker"
    and altered[1] == seen[1] and altered[2] == seen[2],
    "Folk meeting must use canonical public IDs and isolate listener payloads")

local checkpoint, exportReason = factions.export()
assert(checkpoint, exportReason)
local reset, resetReason = factions.restore(nil)
assert(reset, resetReason)
local restored, restoreReason = factions.restore(checkpoint)
assert(restored, restoreReason)
local restoredStock, restoredAddon = factions.group(stock.id), factions.group(addon.id)
assert(restoredStock ~= stock and restoredAddon ~= addon and restoredStock.discovered == true
    and restoredAddon.discovered == true, "discovery must persist with restored faction records")
assert(oddballs.markMet(restoredStock, "direct"))
assert(oddballs.markMet(restoredAddon, "faction"))
-- The real faction lookup accepts a stale record's ID and updates the canonical
-- row. That does not make this detached, undiscovered record a first meeting.
assert(oddballs.markMet({ id = addon.id, discovered = false, oddball = addon.oddball }, "faction"))
delivery(0, 3)
assert(#seen == 2 and #altered == 2, "world restore and stale faction references must not replay meetings")

local later = factions.group(refused.id)
assert(oddballs.markMet(later, "faction") and later.discovered == true)
delivery(0, 3)
assert(#seen == 3 and seen[3] == "builtin", "a refused contact must remain eligible for a later first meeting")

SC_TEST_REPORT = "FOLK_MET_PASS direct=stock faction=addon refresh=preserved restore=quiet refusal=preserved"
