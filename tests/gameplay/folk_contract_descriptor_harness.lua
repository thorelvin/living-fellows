-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local contract = SC.Oddballs.contract
assert(type(contract) == "table" and rawequal(contract, SC.OddballContract),
    "Oddballs did not expose the loaded contract")

local templateFields = {
    archetype = true, firstEligibleOffsetDays = true, id = true,
    identity = true, kind = true, kit = true, name = true, outdoorSite = true,
    recruitment = true, roomContains = true, roomGuard = true, rooms = true,
}
local templateHooks = {
    action = true, canRecruit = true, intentFor = true, menuOptions = true,
    onSpawn = true, pulse = true, siteFor = true, update = true,
}
local validTypes = { string = true, number = true, boolean = true, table = true }

local function text(value)
    return type(value) == "string" and #value > 0
end

local function checkMembers(members, allowed)
    for name, descriptor in pairs(members) do
        assert(type(descriptor) == "table", name .. " has no descriptor")
        assert(descriptor.templateSafe == (allowed[name] == true),
            name .. " template safety does not match the LF adapter boundary")
        if descriptor.type == "function" then
            assert(text(descriptor.args) and text(descriptor.returns)
                and text(descriptor.caller) and text(descriptor.absent),
                name .. " has incomplete callback metadata")
        else
            assert(validTypes[descriptor.type] and text(descriptor.meaning)
                and text(descriptor.default) and type(descriptor.required) == "boolean",
                name .. " has incomplete field metadata")
        end
    end
    for name in pairs(allowed) do
        assert(members[name], "missing template descriptor for " .. name)
    end
end

checkMembers(contract.definition, templateFields)
checkMembers(contract.templateDefinition, { firstEligibleWorldDay = true, recruitedVoice = true, placed = true })
assert(contract.definition.firstEligibleWorldDay == nil and contract.definition.recruitedVoice == nil
    and contract.definition.placed == nil,
    "the add-on-only fields must stay outside the stock definition contract")
checkMembers(contract.callbacks, templateHooks)
checkMembers(contract.storyRules, {})
checkMembers(contract.exports, {})
for _, members in pairs(contract.auxiliary) do checkMembers(members, {}) end
for _, members in pairs(contract.ownerCallbacks) do checkMembers(members, {}) end

local sample = SC.Oddballs.definition("milli_tea_and_trouble")
assert(sample and sample.roomGuard == nil and sample.residentSite == true,
    "the introspection-only contract changed a stock definition")
assert(contract.definition.module.required and not contract.definition.module.templateSafe,
    "the stock owner module must not become template input")
assert(contract.callbacks.onSpawn.absent:find("retry") or contract.callbacks.onSpawn.absent:find("retries"),
    "the contract must record that absent onSpawn leaves setup pending")
assert(contract.callbacks.siteFor.args:find("candidate"),
    "the contract must distinguish vehicle placement with a candidate receipt")
assert(contract.exports.storyRules.type == "table" and contract.callbacks.storyRules == nil,
    "storyRules is a structural export")
print("FOLK_DESCRIPTOR_RUNTIME_PASS")
