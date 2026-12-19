-- SPDX-License-Identifier: MIT
SC_TEST_EXPEDITION_CAR_MATRIX.run()

-- A compatibility wrapper can supply a car descriptor outside the stock enum.
-- Restore historically left an unknown state for the pulse's own recovery.
local Car = LivingFellows.ExpeditionCar
local originalCopy = Car.copyDescriptor
local custom = { state = "custom_saved_car_state", leg = "outbound" }
Car.copyDescriptor = function() return custom end
local restored = Car.restoreDescriptor(custom, {})
Car.copyDescriptor = originalCopy
assert(restored == custom and restored.state == "custom_saved_car_state",
    "restore preserves the unknown state returned by a compatibility wrapper")
