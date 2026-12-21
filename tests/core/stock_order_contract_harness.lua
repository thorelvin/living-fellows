-- SPDX-License-Identifier: MIT
local contract = assert(LivingFellows.OrderContract)
local rows = { "rank\tid\tgroup\tconversation" }
local handlers = {}
local function apply() return true end

for rank = 1, contract.count() do
    local id = assert(contract.idAt(rank))
    local entry = assert(contract.describe(id))
    assert(contract.rank(id) == rank and entry.id == id and entry.rank == rank)
    assert(type(entry.payload) == "string" and entry.payload ~= "")
    assert(type(entry.placements) == "table")
    handlers[id] = apply
    rows[#rows + 1] = table.concat({ rank, id, contract.group(id), tostring(contract.inConversation(id)) }, "\t")
end

contract.checkHandlers(handlers)
handlers.follow = nil
local ok, detail = pcall(contract.checkHandlers, handlers)
assert(not ok and tostring(detail):find("missing stock order apply: follow", 1, true))
handlers.follow = apply
handlers.unlisted = apply
ok, detail = pcall(contract.checkHandlers, handlers)
assert(not ok and tostring(detail):find("unlisted stock order apply: unlisted", 1, true))
assert(contract.describe("unlisted") == nil and contract.idAt(contract.count() + 1) == nil)

local follow = contract.describe("follow")
local firstPlacement = assert(follow.placements[1])
follow.placements[1], follow.group = "moved", "none"
follow = contract.describe("follow")
assert(follow.placements[1] == firstPlacement and follow.group == "atomic", "Follow retains its atomic group placement")

SC_TEST_REPORT = "STOCK_ORDER_CONTRACT_PASS rows=" .. (#rows - 1)
SC_TEST_GOLDEN = table.concat(rows, "\n")
