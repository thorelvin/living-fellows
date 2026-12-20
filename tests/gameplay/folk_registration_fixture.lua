-- SPDX-License-Identifier: MIT

SC_TEST_LOCAL_CAPTURES = {
    ["SCFactions.lua"] = "pollSpawn",
    ["SCOddballs.lua"] = "definitions",
}

local messages = {}
SC_TEST_FOLK_REGISTRATION_MESSAGES = messages
local nativePrint = print
function print(...)
    local parts = {}
    for index = 1, select("#", ...) do parts[index] = tostring(select(index, ...)) end
    messages[#messages + 1] = table.concat(parts, " ")
    return nativePrint(...)
end
