-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local T = SC.Topology
local validate = assert(SC_TEST_CAPTURED_LOCALS.SCSenses.validateVisualCandidates)
local checks, nativeReads, losReads, rows = 0, 0, 0, {}
local function check(value, label)
    checks = checks + 1
    assert(value, "visual boundary read " .. checks .. ": " .. label)
end

local function tile(x)
    local square = { x = x, y = 0, z = 0 }
    function square:getDoorTo(other)
        nativeReads = nativeReads + 1
        return self.doors and self.doors[other]
    end
    function square:getWindowTo(other)
        return self.windows and self.windows[other]
    end
    function square:getWallHoppableTo(other)
        return self.fences and self.fences[other]
    end
    function square:isBlockedTo() return false end
    return square
end

local function actor(square, class)
    local value = { x = square.x + 0.5, y = 0.5, z = 0, square = square, __class = class }
    function value:isDead() return false end
    function value:getHealth() return 100 end
    function value:CanSee() return true end
    return value
end

local from, to = tile(0), tile(1)
local observer, other = actor(from, "IsoPlayer"), actor(from, "IsoPlayer")
local one, two = actor(to, "IsoZombie"), actor(to, "IsoZombie")
local door = { open = false }
function door:IsOpen() return self.open end
from.doors = { [to] = door }
function getCell() return {} end
local los = "Clear"
LosUtil = { lineClear = function()
    losReads = losReads + 1
    return los
end }

local function sample(label, expectProtected)
    nativeReads, losReads = 0, 0
    local threats, immediate, _, _, _, _, receipt =
        validate(observer, observer, from, {}, nil, { one, two }, 8, 4, 10000)
    check(receipt.visualChecks == 2 and receipt.visualDeferred == 0 and #threats == 2,
        "two distinct zombies on the same square are validated")
    check(threats[1].safeBarrier == expectProtected and threats[2].safeBarrier == expectProtected
        and #immediate == (expectProtected and 0 or 2), "closed and open danger classification")
    rows[#rows + 1] = label .. "|" .. tostring(expectProtected) .. "|" .. #immediate
        .. "|" .. receipt.visualChecks .. "|" .. receipt.visualDeferred
    return nativeReads, losReads
end

local closed, visualLos = sample("closed_door", true)
check(visualLos == 2, "the native strike LOS executes for both protected contacts")
from.doors[to] = nil
local opened = sample("removed_door_next_slice", false)
check(opened >= 1, "the next slice reads the changed boundary anew")
check(closed == 1 and opened == 1, "direct, strike, and cross-contact reads share one boundary")

local function scope()
    return assert(T.newStrikeBarrierReadScope())
end

local shared = scope()
check(select(2, shared.between(from, to)) == "open"
    and select(2, shared.between(to, from)) == "open", "both directions are legal reads")
nativeReads = 0
shared = scope()
shared.between(from, to)
shared.between(to, from)
shared.between(from, to)
check(nativeReads == 2, "reverse direction has its own observation")
nativeReads = 0
T.barrierBetween(from, to)
T.barrierBetween(from, to)
check(nativeReads == 2, "calls outside a visual slice always read the native boundary")
rows[#rows + 1] = "public_boundary_reads|" .. nativeReads

from.windows = { [to] = {} }
shared = scope()
local windowBlocked, windowReason = shared.strike(observer, one, "shove", nil, { allowClosedWindow = true })
local windowPass = shared.strike(observer, one, "melee", nil, { allowClosedWindow = true })
check(windowBlocked and windowReason == "closed_window" and not windowPass,
    "a shared boundary retains the action-dependent closed-window policy")
los = "Blocked"
local blocked, reason = shared.strike(observer, one, "melee", nil, { allowClosedWindow = true })
check(blocked and reason == "blocked_los", "changed native LOS is observed with a reused boundary")
rows[#rows + 1] = "window_and_native_los|" .. windowReason .. "|" .. tostring(windowPass) .. "|" .. reason
los = "Clear"
from.windows = nil

local fence = {}
function fence:isTallHoppable() return true end
from.fences = { [to] = fence }
local weapon = { canAttackPierceTransparentWall = function(_, who) return who == observer end }
shared = scope()
local allowed = shared.strike(observer, one, "melee", weapon)
local forbidden, fenceReason = shared.strike(other, one, "melee", weapon)
check(not allowed and forbidden and fenceReason == "high_fence",
    "same raw fence preserves each actor's weapon permission")
rows[#rows + 1] = "actor_specific_fence|" .. tostring(allowed) .. "|" .. fenceReason
from.fences = nil

do
    local priorBarrier = T.barrierBetween
    local midSlice = scope()
    midSlice.between(from, to)
    T.barrierBetween = function() return door, "door" end
    check(T.newStrikeBarrierReadScope() == nil, "skip optimization around a provider override")
    check(select(1, midSlice.between(from, to)) == door, "the existing scope still honors a new provider")
    T.barrierBetween = priorBarrier
    nativeReads = 0
    midSlice.between(from, to)
    check(nativeReads == 1, "a scope retired by an override never resumes stale readings")
end

SC_TEST_GOLDEN = table.concat(rows, "\n")
SC_TEST_REPORT = "VISUAL_BARRIER_READ_SCOPE_PASS checks=" .. checks
    .. " closed_raw_reads=" .. closed .. " removed_raw_reads=" .. opened
    .. " protected_los_calls=" .. visualLos
