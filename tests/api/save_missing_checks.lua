-- SPDX-License-Identifier: MIT
-- Run once with the API payload and once with the pre-API payload, without an
-- installed owner, to exercise a downgrade and missing add-on load and save.
local SC = LivingFellows
local key = "LF_AddonsV1"
local data = { counter = 3, nested = { "set", [7] = true } }
local entry = { version = "1", limits = { entries = 16, depth = 3 }, data = data }
local original = { schema = 1, addons = { ["fixture.save-normal"] = entry } }
ModData.add(key, original)
assert(SC.Persistence.restore({}) and SC.Persistence.save({}))
assert(ModData.get(key) == original and original.addons["fixture.save-normal"] == entry
    and entry.data == data and data.counter == 3 and data.nested[1] == "set" and data.nested[7] == true,
    "save and reload without an owner must preserve the original add-on key and data")
SC_ADDON_HARNESS_REPORT = "A4_SAVE_MISSING_PASS preserving unknown world key and exact data"
