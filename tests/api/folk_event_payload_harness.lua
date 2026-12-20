-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local api, host, bus = SC.API, SC.ApiHost, SC.Lifecycle
local scheduled, registrations
registrations = 0
host.startRuntime({
    lowestStockPriority = function(lane)
        assert(lane == "background")
        return 2
    end,
    register = function(name, _, _, pulse)
        assert(name == "api.events")
        scheduled, registrations = pulse, registrations + 1
        return true
    end,
    unregister = function(name)
        assert(name == "api.events")
        scheduled = nil
        return true
    end,
})
assert(registrations == 0 and not bus.has("folk.met") and not bus.has("folk.recruited"),
    "Folk events have no background work without subscriptions")

local function addon(id, version)
    return assert(api.addon({ id = id, name = id, version = "1.0", api = version }))
end
local writer, reader = addon("fixture.folk-a", "1.2"), addon("fixture.folk-z", "1.2")
local legacy = addon("fixture.old", "1.0")
local seen = {}

local function observe(name)
    return function(payload)
        seen[#seen + 1] = { name = name, data = payload }
    end
end

for _, name in ipairs({ "folk.met", "folk.recruited" }) do
    assert(writer.events.on(name, function(payload)
        payload.folk = "fixture.folk-a:changed"
        payload.companion = "sc-altered"
        payload.replaced = true
    end))
    assert(reader.events.on(name, observe(name)), "both Folk events are public subscriptions")
end
assert(legacy.events.on("companion.recruited", observe("companion.recruited")))
assert(not bus.has("folk.met") and not scheduled, "loading add-ons only collects their subscriptions")
assert(host.seal())
SC.State = { active = true }
assert(scheduled and registrations == 1, "Folk uses the existing single delivery task")

local canonical = "fixture.folk-z:roadside-tinker"
local meeting = { folk = canonical, actor = { id = "sc-raw" }, companion = "sc-raw" }
local recruited = { folk = canonical, companion = "sc-committed", actor = { id = "sc-raw" } }
local invalid = {
    {}, { folk = false }, { folk = {} }, { folk = "milli_tea_and_trouble" },
    { folk = "Fixture.folk:wrong_owner_case" }, { folk = "example.folk:UPPER" },
    { folk = "example.folk:family:voice" }, { folk = "xy:short-namespace" },
    { folk = "example.folk:" .. string.rep("x", 48) },
    { folk = "example.folk:tinker  " }, setmetatable({ folk = "builtin" }, {}),
}
for _, payload in ipairs(invalid) do
    payload.companion = "sc-committed"
    bus.notify("folk.met", payload)
    bus.notify("folk.recruited", payload)
end
bus.notify("folk.recruited", { folk = canonical })
bus.notify("folk.recruited", { folk = canonical, companion = { id = "sc-leak" } })
bus.notify("folk.recruited", { folk = canonical, companion = "player" })
bus.notify("folk.met", meeting)
bus.notify("folk.met", { folk = "builtin" })
bus.notify("companion.recruited", { companion = "sc-committed", at = 41, folk = canonical })
bus.notify("folk.recruited", recruited)
meeting.folk, recruited.folk, recruited.companion = "builtin", "builtin", "sc-mutated-source"
assert(#seen == 0, "Folk events never invoke listeners inline")
scheduled(0, 3)
assert(#seen == 4, "malformed Folk payloads never enter the public queue")

local met, stockMet, old, joined = seen[1], seen[2], seen[3], seen[4]
assert(met.name == "folk.met" and met.data.folk == canonical and met.data.companion == nil
    and met.data.actor == nil and met.data.replaced == nil and met.data ~= meeting,
    "Folk meeting payload is an isolated plain copy of the approved fields")
assert(stockMet.name == "folk.met" and stockMet.data.folk == "builtin")
assert(old.name == "companion.recruited" and old.data.companion == "sc-committed"
    and old.data.at == 41 and old.data.folk == nil, "legacy recruitment payload is unchanged")
assert(joined.name == "folk.recruited" and joined.data.folk == canonical
    and joined.data.companion == "sc-committed" and joined.data.actor == nil
    and joined.data.replaced == nil and joined.data ~= recruited,
    "Folk recruitment payload is copied on enqueue and for each subscriber")
assert(getmetatable(met.data) == nil and getmetatable(joined.data) == nil)

for _, name in ipairs({ "folk.met", "folk.recruited" }) do
    assert(writer.events.off(name) and reader.events.off(name))
    assert(not bus.has(name), "last Folk listener releases the native hook")
end
assert(legacy.events.off("companion.recruited") and not scheduled)
bus.notify("folk.met", { folk = "builtin" })
bus.notify("folk.recruited", { folk = "builtin", companion = "sc-committed" })
assert(#seen == 4 and not scheduled, "unwatched Folk events schedule no work")
SC_TEST_REPORT = "API_FOLK_EVENT_PAYLOAD_PASS"
