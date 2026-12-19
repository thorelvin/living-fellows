-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local commands = SC.Commands
assert(SC.role("orders") == commands, "orders resolves the loaded Commands service")
assert(type(commands.peek) == "function" and type(commands.restore) == "function")
local substitute = { peek = function() return "substitute order" end }
SC.Commands = substitute
assert(SC.role("orders").peek() == "substitute order", "orders uses the current Commands slot")
SC.Commands = nil
assert(SC.role("orders") == nil, "orders preserves an absent Commands slot")
SC.Commands = commands
SC_TEST_REPORT = "ORDERS_ROLE_PASS"
