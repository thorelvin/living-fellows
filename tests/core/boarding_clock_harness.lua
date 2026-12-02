-- SPDX-License-Identifier: MIT
local utility = LivingFellows.GameplayUtil
local now, tick = utility.activeNowMs, utility.advanceActiveClock
assert(now() == nil)
local origin = SC_TEST_CLOCK
local function close(expected)
    local elapsed = now() - origin
    assert(math.abs(elapsed - expected) < 0.01, "expected active milliseconds " .. expected .. ", got " .. elapsed)
end
BOARDING_FRAME_SECONDS = 1 / 60
for frame = 1, 60 do tick(frame) end
close(1000)
tick(60)
close(1000)

BOARDING_FRAME_SECONDS = 1 / 30
for frame = 61, 90 do tick(frame) end
close(2000)

SC_TEST_CLOCK = SC_TEST_CLOCK + 2514000
close(2000)
BOARDING_PAUSED, BOARDING_FRAME_SECONDS = true, 2514
tick(91)
close(2000)
BOARDING_PAUSED = false
tick(92)
close(2250)

getGameTime = nil
SC_TEST_CLOCK = SC_TEST_CLOCK + 34
tick(93)
close(2284)
SC_TEST_CLOCK = SC_TEST_CLOCK + 2514000
tick(94)
close(2534)
print("EXPEDITION_BOARDING_CLOCK_PASS")
