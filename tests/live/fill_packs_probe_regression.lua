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

local function observe(off, homeReport, most, elapsed)
    debrief = homeReport
    local checks, finished, stopped = 0, false, false
    local allPassed = true
    local H = { phase = "fill_packs_watch", phaseStartedAt = 0, config = { fill_packs_off = off },
        fillPacksFixture = { trip = trip, crew = {}, most = most, stopTrace = function() stopped = true end } }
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
print("FILL_PACKS_PROBE_PASS")
