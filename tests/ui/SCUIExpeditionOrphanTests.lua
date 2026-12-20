-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local categories, presets = SC.SupplyCategories, SC.UIExpeditionPresets
local planner, profile = SC.UIExpeditions, SC.UIProfile
local missingId = "test.removal:tools"

local files = {}
function getModStorage()
    return {
        exists = function(_, path) return files[path] ~= nil end,
        reader = function(_, path)
            local data, offset = files[path], 1
            if not data then return nil end
            return {
                readLine = function()
                    if offset > #data then return nil end
                    local lineEnd = data:find("\n", offset, true)
                    local line = data:sub(offset, lineEnd - 1)
                    offset = lineEnd + 1
                    return line
                end,
                close = function() end,
            }
        end,
        writer = function(_, path)
            return { write = function(_, data) files[path] = data end, close = function() end }
        end,
    }
end

local function newModel()
    return presets.create({
        tasks = { { value = "scout" }, { value = "search" }, { value = "fish" },
            { value = "wood" }, { value = "fuel" } },
        traps = {}, styles = { { value = "stealth" } }, hours = { { value = 2 } },
        travel = { { value = "road" } }, categories = categories.searchOptions,
        isMissingSearchCategory = categories.isMissingAddon,
        quantities = { { value = 4 }, { value = 12 } },
    })
end

local function writeRows(rows)
    local identity = function(data) return data end
    assert(profile.dataset("expedition-presets", identity, identity):save(rows))
end

local draft = { kind = "search", category = missingId, review = true, placeId = "old-site" }
local rebuilds, released = 0, true
local detail = { expeditionDraft = draft, rebuild = function(self, keep)
    released = released and self.expeditionDraft == nil and keep == false
    rebuilds = rebuilds + 1
end }
local messages, originalPrint = {}, print
local function record(message)
    messages[#messages + 1] = message
end
print = record

planner.onButton(detail, { scExpeditionAction = "cancel_launch" })
detail.expeditionDraft = draft
planner.onButton(detail, { scExpeditionAction = "cancel_launch" })
print = originalPrint
assert(released and rebuilds == 2 and #messages == 1 and messages[1]:find(missingId, 1, true),
    "orphan planner draft must drop and log once before acting")

local stock = "Stock\tsearch\troad\t2\tstealth\t0\tfood\t4"
local added = "Tools\tsearch\troad\t2\tstealth\t0\t" .. missingId .. "\t12"
writeRows({ stock, added })
local checkpoint = {}
for path, data in pairs(files) do checkpoint[path] = data end
local removed = newModel()
print = record
local rows, state = removed.list()
local count = #removed.list()
print = originalPrint
assert(state == "ok" and #rows == 1 and rows[1].name == "Stock",
    "missing category must not damage the profile or hide stock presets")
assert(count == 1 and #messages == 2 and messages[2]:find(missingId, 1, true),
    "missing preset must log once per model")

writeRows({ stock, "Malformed\tsearch\troad\t2\tstealth\t0\tunknown\t4" })
rows, state = newModel().list()
assert(state == "recovered" and #rows == 1 and rows[1].name == "Stock",
    "malformed stock category still uses profile recovery")
writeRows({ stock, (added:gsub("\t12$", "\t17")) })
rows, state = newModel().list()
assert(state == "damaged" and #rows == 0,
    "an invalid missing category row cannot validate as an empty profile")

files = checkpoint
assert(categories.add({ id = missingId, label = "Tools", maxQuantity = 12, items = { "Base.Hammer" } }))
rows, state = newModel().list()
assert(state == "ok" and #rows == 2 and rows[2].category == missingId and rows[2].quantity == 12,
    "valid add-on preset belongs to its original category")
print = originalPrint
print("EXPEDITION_PLANNER_ORPHAN_PASS draft=2 logged=1 stock=preserved malformed=rejected reinstall=preserved")
