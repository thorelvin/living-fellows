-- SPDX-License-Identifier: MIT
BOARDING_PAUSED, BOARDING_FRAME_SECONDS = false, 0
function isGamePaused() return BOARDING_PAUSED end
local time = { getRealworldSecondsSinceLastUpdate = function() return BOARDING_FRAME_SECONDS end }
function getGameTime() return time end
