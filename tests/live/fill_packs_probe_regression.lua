-- SPDX-License-Identifier: MIT
local Probe = SCRealSandboxHarnessProbes.SCFillPacksProbe
local trip, debrief = "probe-trip", nil
LivingFellows = {
    GameplayUtil = {},
    Expedition = { current = function() return nil end, lastDebrief = function() return debrief end },
}
function getCell() return { getZombieList = function() return { size = function() return 0 end } end } end

local function report(acquired, stored, reason)
    local receipts, items = {}, {}
    for index = 1, acquired do
        receipts[index] = { id = tostring(index) }
        items[index] = { id = tostring(index), stored = index <= stored }
    end
    return { acquisitions = receipts, endReason = reason, integration = { tripId = trip, items = items, members = {} } }
end

local function observe(off, homeReport, most, elapsed, overflow)
    debrief = homeReport
    local checks, finished, stopped = 0, false, false
    local allPassed = true
    local H = { phase = "fill_packs_watch", phaseStartedAt = 0,
        config = { fill_packs_off = off, fill_packs_overflow = overflow },
        fillPacksFixture = { trip = trip, crew = {}, trace = {}, most = most,
            stopTrace = function() stopped = true end } }
    local function check(_, passed)
        checks = checks + 1
        allPassed = allPassed and passed == true
    end
    local function result() error("unexpected active-trip timeout") end
    local function finish(phase) finished = phase == "finish" end
    Probe.step(H, elapsed, check, result, finish)
    assert(stopped == finished, "delivery trace ends with the probe")
    return finished, checks == 2 and allPassed
end

local finished, passed = observe("true", report(1, 1, "quantity_met"), 1, 117000)
assert(finished and passed, "FillPacksOff passes after its one requested item is stored")
finished, passed = observe("true", report(1, 1, "search_deadline"), 1, 117000)
assert(finished and not passed, "FillPacksOff must have ended at quantity_met")
finished = observe("false", report(20, 1, "search_deadline"), 20, 263000)
assert(not finished, "FillPacksOn keeps watching until the rest is stored")
finished, passed = observe("false", report(20, 1, "search_deadline"), 20, 720001)
assert(finished and not passed, "FillPacksOn fails at the existing deadline if only one item was stored")
finished, passed = observe("false", report(1, 1, "search_deadline"), 1, 263000)
assert(finished and not passed, "FillPacksOn must have brought back more than one item")
finished, passed = observe("false", report(20, 20, "search_deadline"), 20, 300000)
assert(finished and passed, "FillPacksOn passes when every exact receipt is stored after search_deadline")

local ground = { id = "2", fullType = "Base.Hammer" }
local moreGround = { id = "3", fullType = "Base.Rope" }
local shelf = { id = "1", fullType = "Base.TinnedBeans" }
local function worldSquare(...)
    local items = { ... }
    local objects = {}
    function objects:size() return #items end
    function objects:get(index)
        local item = items[index + 1]
        if item then return { getItem = function() return item end } end
    end
    return { getWorldObjects = function() return objects end }
end
local tiles = { [10] = worldSquare(ground), [11] = worldSquare(moreGround) }
local SC = LivingFellows
SC.BaseLife = {
    active = function()
        return { zones = {
            { id = "zone:overflow", x1 = 10, y1 = 10, z = 0, lootOverflow = true },
            { id = "zone:expansion", x1 = 11, y1 = 10, z = 0, lootOverflow = true },
        } }
    end,
    storageRows = function() return { { id = "food", container = { shelf } } } end,
    resolveContainer = function(storage) return storage.container end,
}
SC.GameplayUtil.itemStableId = function(item) return item.id end
SC.GameplayUtil.itemType = function(item) return item.fullType end
SC.GameplayUtil.inventoryItems = function(items) return items end
SC.GameplayUtil.gridSquare = function(x) return tiles[x] end
local overflowReport = report(3, 1, "search_deadline")
local rows = overflowReport.integration.items
rows[1].itemType, rows[1].storageId = shelf.fullType, "food"
rows[2].itemType, rows[2].released = ground.fullType, true
rows[3].itemType, rows[3].released = moreGround.fullType, true
overflowReport.acquisitions[1].itemType = shelf.fullType
overflowReport.acquisitions[2].itemType = ground.fullType
overflowReport.acquisitions[3].itemType = moreGround.fullType
rows[2].destination = { kind = "sorting_floor", zoneId = "zone:overflow", x = 10, y = 10, z = 0 }
rows[3].destination = { kind = "sorting_floor", zoneId = "zone:expansion", x = 11, y = 10, z = 0 }
finished, passed = observe("false", overflowReport, 3, 300000, "true")
assert(finished and passed, "the probe verifies exact receipts on shelves and on multiple overflow tiles")
tiles[11] = worldSquare({ id = "other" }, moreGround)
finished, passed = observe("false", overflowReport, 3, 300000, "true")
assert(finished and passed, "the last entry in a native floor list can hold the receipt")
tiles[11] = worldSquare(moreGround, moreGround)
finished, passed = observe("false", overflowReport, 3, 720001, "true")
assert(finished and not passed, "a duplicate native item on a floor fails the probe")
tiles[11] = worldSquare(moreGround)
tiles[11]:getWorldObjects().size = function() return 2 end
finished, passed = observe("false", overflowReport, 3, 720001, "true")
assert(finished and not passed, "an unreadable floor entry prevents proof of exclusive custody")
local oversized = tiles[11]:getWorldObjects()
oversized.size = function() return 4097 end
oversized.get = function(_, index)
    return { getItem = function() return index == 0 and moreGround or { id = "other" } end }
end
finished, passed = observe("false", overflowReport, 3, 720001, "true")
assert(finished and not passed, "a truncated native floor list cannot prove exclusive custody")
tiles[11] = worldSquare(moreGround)
moreGround.id = "different-tool"
finished, passed = observe("false", overflowReport, 3, 720001, "true")
assert(finished and not passed, "a floor receipt with no matching native cargo fails the probe")
SC_TEST_REPORT = "FILL_PACKS_PROBE_PASS"
