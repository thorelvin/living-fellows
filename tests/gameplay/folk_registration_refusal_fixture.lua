-- SPDX-License-Identifier: MIT

-- Inject the malformed stock fields before the module builds its registry.
local kevin = '{ id = "window_spiffo_kevin", name = "Kevin Dupree",'
local clem = '{ id = "duelist_clem_sutter", name = "Clem Sutter",'
SC_TEST_LOCAL_PROBES = {
    ["SCOddballs.lua"] = {
        { kevin, kevin .. " inventedField = true," },
        { clem, '{ id = "duelist_clem_sutter", name = false,' },
    },
}
