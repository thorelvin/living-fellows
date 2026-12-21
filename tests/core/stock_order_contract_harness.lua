-- SPDX-License-Identifier: MIT
local contract = assert(LivingFellows.OrderContract)
local registry = LivingFellows.OrderRegistry.new()
local rows = { "rank\tid\tgroup\tconversation" }

for rank = 1, contract.count() do
    local id = assert(contract.idAt(rank))
    local entry = assert(contract.describe(id))
    assert(contract.rank(id) == rank and entry.id == id and entry.rank == rank)
    assert(type(entry.payload) == "string" and entry.payload ~= "")
    assert(type(entry.placements) == "table")
    rows[#rows + 1] = table.concat({ rank, id, contract.group(id), tostring(contract.inConversation(id)) }, "\t")
end

local function refused(reason, callback, ...)
    local ok, detail = pcall(callback, ...)
    assert(not ok and tostring(detail):find(reason, 1, true), tostring(detail))
end

assert(registry.resolve("follow") == nil and registry.resolveAt(contract.rank("follow")) == nil)
assert(registry.resolve("unlisted") == nil and registry.resolveAt(contract.count() + 1) == nil)
assert(contract.describe("unlisted") == nil and contract.idAt(contract.count() + 1) == nil)
refused("unknown stock order unlisted", registry.register, "unlisted", function() end)
refused("missing stock apply for follow", registry.register, "follow", {})

local actor, entry, state, payload, player, receipt = {}, {}, {}, {}, {}, {}
local callbacks, calls = {}, 0
for rank = contract.count(), 1, -1 do
    local id = assert(contract.idAt(rank))
    local function apply(who, record, current, data, sender)
        assert(who == actor and record == entry and current == state and data == payload and sender == player)
        calls = calls + 1
        return false, id, receipt
    end
    callbacks[id] = apply
    if id ~= "follow" then
        assert(registry.resolve(id) == nil and registry.resolveAt(rank) == nil)
        registry.register(id, apply)
        local rankedId, rankedApply = registry.resolveAt(rank)
        assert(rankedId == id and rankedApply == apply and registry.resolve(id) == apply)
    end
end
refused("unregistered stock order follow", registry.seal)
assert(registry.resolve("follow") == nil and registry.resolveAt(contract.rank("follow")) == nil)
registry.register("follow", callbacks.follow)
refused("duplicate stock order follow", registry.register, "follow", function() end)
assert(calls == 0, "registration must not invoke an order")
registry.seal()
for rank = 1, contract.count() do
    local rankedId, rankedApply = registry.resolveAt(rank)
    assert(rankedId == contract.idAt(rank) and rankedApply == callbacks[rankedId])
    assert(registry.resolve(rankedId) == rankedApply)
end
refused("stock orders are sealed", registry.register, "follow", callbacks.follow)
local rejected, reason, result = registry.resolve("follow")(actor, entry, state, payload, player)
assert(rejected == false and reason == "follow" and result == receipt and calls == 1,
    "the registered callback preserves its arguments and return tuple")

local follow = contract.describe("follow")
local firstPlacement = assert(follow.placements[1])
follow.placements[1], follow.group = "moved", "none"
follow = contract.describe("follow")
assert(follow.placements[1] == firstPlacement and follow.group == "atomic", "Follow retains its atomic group placement")

SC_TEST_REPORT = "STOCK_ORDER_CONTRACT_PASS rows=" .. (#rows - 1) .. " registry=reverse,rank,seal,apply"
SC_TEST_GOLDEN = table.concat(rows, "\n")
