-- SPDX-License-Identifier: MIT
-- Engine objects referenced at load time by the three installed Lua classes.
ISInventoryPage = {}
ArrayList = { new = function() return {} end }
function getText(key) return key end
function round(number) return math.floor(number + 0.5) end
