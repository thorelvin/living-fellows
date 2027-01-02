-- SPDX-License-Identifier: MIT
-- Exercise the real runtime registrations with every terminal closed.
local SC, T = LivingFellows, TERMINAL_TEST
local tasks, registrations, transmissions, tick = {}, {}, 0, nil
SC.State, SC.Identity = {}, { release = "fixture", bridgeProtocol = "fixture", gameVersion = "fixture" }
SC.Actor = { checkBridge = function() return true end }
SC.Persistence = { restore = function() return true end }
SC.Scheduler = {
    reset = function() tasks, registrations = {}, {} end,
    register = function(name, intervalMs, priority, callback, options)
        tasks[name] = callback
        local fields = {name, intervalMs, priority, options.lane}
        if options.initialDelayMs then fields[#fields + 1] = "delay=" .. options.initialDelayMs end
        if options.maxDelayMs then fields[#fields + 1] = "max=" .. options.maxDelayMs end
        if options.enabled == false then fields[#fields + 1] = "disabled" end
        if options.fixedInterval then fields[#fields + 1] = "fixed" end
        if options.reportFailure then fields[#fields + 1] = "reports" end
        if options.continuations then fields[#fields + 1] = "continues" end
        registrations[#registrations + 1] = table.concat(fields, " ")
        return true
    end,
}
Events = { OnTick = { Add = function(callback) tick = callback end, Remove = function() tick = nil end } }
ISInventoryPage = { selectContainer = function() end, setNewContainer = function() end }
getTimestampMs = function() return T.now end
local ready, reason, started = SC.Runtime.start()
assert(ready and started and tick and tasks["terminal-callback"], tostring(reason))

local expectedCadence = [[
decision 1 100 critical
vitals 25 80 critical
vehicle 250 70 critical
looped-emotes 500 65 normal
driving 250 60 normal
convoy 250 60 normal
taxi-service 250 59 normal
trader-visits 250 59 normal
roadside-encounters 100 59 normal
camp-pickup 250 59 normal
restore 1000 50 high
trade-recovery 500 45 high
spawn-completion 100 32 normal
encounter-spawn 5000 31 background
first-hour-guidance 1000 10 background
factions 1000 30 normal continues
ui-refresh 50 20 background max=1 disabled fixed
nearby-inventory 250 22 background delay=220
computer-services 1000 21 background delay=890
people-search 16 21 background max=100 disabled fixed
place-watches 1000 21 background disabled fixed continues
addon-dialogue 250 21 background max=1000 disabled fixed
addon-scenes 250 21 background max=1000 disabled fixed
place-clearing 100 21 background disabled fixed
building-scan 100 21 background fixed
terminal-callback 100 21 background fixed
bridge-generation 1000 21 background
base-maintenance 2000 19 background delay=1810 continues
infection-crisis 500 18 normal
community 1000 17 background
banter 1000 16 background max=5000
companion-gifts 5000 15 background
key-spotting 1000 15 background
gaze 33 15 background fixed
gestures 1000 15 background
diary 2000 14 background
persistence-request 30000 10 background reports
persistence 50 9 background fixed reports continues
]]
assert(table.concat(registrations, "\n") .. "\n" == expectedCadence,
    "runtime registration order or cadence changed:\n" .. table.concat(registrations, "\n"))

local diagnostics = SC.Diagnostics
local function runTask(name, current, budget)
    T.now = current
    local guarded, handled = diagnostics.guard(name, nil, tasks[name], current, budget)
    assert(guarded and handled == true, name .. " did not complete: " .. tostring(handled))
end

if SC.Terminal.window then SC.Terminal.window:close() end
assert(SC.Terminal.window == nil, "the background callback has no open terminal")
local ledger, tod = {}, 2.9
ModData = { getOrCreate = function() return ledger end }
getGameTime = function() return { getWorldAgeHours = function() return T.hours end,
    getTimeOfDay = function() return tod end } end
getZomboidRadio = function() return { SendTransmission = function() transmissions = transmissions + 1 end } end
local unexpectedWork = 0
local function forbidBackgroundWork()
    unexpectedWork = unexpectedWork + 1
    error("closed terminal callback performed unrelated work")
end
getCell = forbidBackgroundWork
SC.BuildingScan = { pulse = forbidBackgroundWork }
SC.TerminalHardware = { pulse = forbidBackgroundWork }
SC.TerminalLockPhone.reset()
SC.TerminalLockRadio.reset()
SC.TerminalLocks.reset()
T.hours, T.now = 50.9, 1000
local state = { seed = 81731, identity = "interface-radio", lock = { kind = "radio" } }
assert(SC.TerminalLockRadio.register(state), "recovery radio registers its pending serial")
runTask("terminal-callback", T.now)
assert(transmissions == 0, "a closed terminal does not send before the scheduled recovery night")
T.hours, tod = 51.01, 3.01
local phonePulse = SC.TerminalLockPhone.pulse
SC.TerminalLockPhone.pulse = function() error("fixture phone failure") end
runTask("terminal-callback", 2000)
SC.TerminalLockPhone.pulse = phonePulse
assert(transmissions == 1 and SC.Terminal.window == nil,
    "the scheduled radio still broadcasts when the phone throws and the terminal is closed")
assert(diagnostics.snapshot()["terminal-lock-phone:global"].consecutiveFailures == 1,
    "the phone owns the terminal callback failure")
SC.TerminalLockRadio.reset()
ledger.pending = {}
for index = 1, 10 do runTask("terminal-callback", 2000 + index * 1000) end
assert(transmissions == 1 and unexpectedWork == 0,
    "an idle callback with no pending calls performs no broadcast or world work")

SC.Performance = { preciseNowMs = function() return T.now end }
local calls, gridFails, buildingBudget = {}, true, nil
local function mark(name)
    calls[#calls + 1] = name
end
SC.TerminalHardware = { pulse = function() mark("hardware") end }
SC.RadioWork = { pulse = function() mark("radio") end }
-- An add-on's protected buildings end and top up on this slice (0.27.466).
SC.PlaceProtection = { pulse = function() mark("protection") end }
SC.GridControl = { pulse = function()
    mark("grid")
    if gridFails then error("fixture grid failure") end
end }
SC.PowerNight = { pulse = function() mark("night") end }
SC.GeneratorServices = { pulse = function() mark("generators") end }
SC.BuildingControls = { pulse = function(remaining)
    buildingBudget = remaining
    mark("controls")
end }
local function runComputer(current, expectedCalls)
    calls, buildingBudget = {}, nil
    runTask("computer-services", current, 0.625)
    local actualCalls = table.concat(calls, " ")
    assert(actualCalls == expectedCalls,
        "expected computer calls " .. expectedCalls .. ", got " .. actualCalls)
    assert(type(buildingBudget) == "function" and buildingBudget() == 0.625,
        "building controls receives the original budget callback")
end

for current = 20000, 22000, 1000 do
    runComputer(current, "hardware radio protection grid night generators controls")
end
local snapshot = diagnostics.snapshot()
local grid = snapshot["grid-control:global"]
assert(grid and grid.state == "open" and grid.disabled and grid.consecutiveFailures == 3,
    "only GridControl opens a circuit after three consecutive failures")
for key, entry in pairs(snapshot) do
    assert(key == "grid-control:global" or entry.state == "closed", key .. " circuit opened")
end
runComputer(23000, "hardware radio protection night generators controls")
runComputer(23500, "hardware radio protection night controls")
runComputer(22900, "hardware radio protection night generators controls")
assert(diagnostics.snapshot()["grid-control:global"].count == 3,
    "the open circuit skips GridControl while all healthy services keep running")
T.now = grid.retryAt
assert(diagnostics.snapshot()["grid-control:global"].state == "half_open", "GridControl is ready to retry")
gridFails = false
runComputer(T.now, "hardware radio protection grid night generators controls")
grid = diagnostics.snapshot()["grid-control:global"]
assert(grid.state == "closed" and grid.consecutiveFailures == 0 and grid.recoveries == 1,
    "a successful retry closes the GridControl circuit")

SC_TEST_REPORT = (SC_TEST_REPORT or "") .. "; Closed terminal PASS: scheduled radio only; idle callback has no world reads"
    .. "; Runtime tasks PASS: all 32 registrations unchanged; isolated GridControl and terminal phone faults"
