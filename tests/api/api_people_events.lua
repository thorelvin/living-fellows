-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local api, host, bus = SC.API, SC.ApiHost, SC.Lifecycle
local scheduled
host.startRuntime({
    lowestStockPriority = function() return 2 end,
    register = function(name, _, _, pulse)
        assert(name == "api.events")
        scheduled = pulse
        return true
    end,
    unregister = function(name)
        assert(name == "api.events")
        scheduled = nil
        return true
    end,
})

local function add(id, version)
    return assert(api.addon { id = id, name = id, version = "1.0", api = version })
end
local old10 = add("example.event-a", "1.0")
local old12 = add("example.event-b", "1.2")
local mutator = add("example.event-c", "1.3")
local current = add("example.event-d", "1.3")
local rows, raw = {}, {}
local shared = { "companion.recruited", "companion.left", "companion.died", "order.changed" }
local new = { "spawn.finished", "person.left", "person.died" }
local fields = {
    ["companion.recruited"] = { "companion", "at", "source", "key" },
    ["companion.left"] = { "companion", "reason", "at", "source" },
    ["companion.died"] = { "companion", "at", "cause" },
    ["folk.met"] = { "folk", "person" },
    ["spawn.finished"] = { "request", "key", "source", "how", "recruited", "outcome", "id", "reason" },
    ["person.left"] = { "id", "key", "source", "reason", "at" },
    ["person.died"] = { "id", "key", "source", "at" },
    ["order.changed"] = { "companion", "order", "previous", "serial" },
}

local function observe(handle, version, name)
    assert(handle.events.on(name, function(payload)
        assert(type(payload) == "table" and getmetatable(payload) == nil)
        for field in pairs(payload) do
            local matches = false
            for _, allowed in ipairs(fields[name]) do if field == allowed then matches = true end end
            assert(matches, "an unapproved lifecycle field escaped")
        end
        if version ~= "1.3" then
            assert(payload.source == nil and payload.key == nil and payload.cause == nil and payload.person == nil,
                "legacy subscriber received an API 1.3 addition")
        end
        local row = { version, name }
        for _, field in ipairs(fields[name]) do
            local value = payload[field]
            row[#row + 1] = value == nil and "-" or tostring(value)
        end
        rows[#rows + 1] = table.concat(row, "\t")
    end))
end

for _, name in ipairs(shared) do
    observe(old10, "1.0", name)
    observe(old12, "1.2", name)
    bus.on(name, "verify-legacy-table", function(payload)
        raw[#raw + 1] = payload
        assert(payload.source == nil and payload.key == nil and payload.cause == nil,
            "legacy lifecycle table changed shape")
    end)
end
observe(old12, "1.2", "folk.met")
for _, name in ipairs(new) do
    for _, old in ipairs({ old10, old12 }) do
        local accepted, reason = old.events.on(name, function() error("older add-on received a new event") end)
        assert(not accepted and reason == "event_not_public")
        accepted, reason = old.events.off(name)
        assert(not accepted and reason == "event_not_public")
    end
end
for name in pairs(fields) do
    assert(mutator.events.on(name, function(payload)
        payload.person, payload.source, payload.id = "sc-forged", "spoofed.owner", "sc-forged"
    end))
    observe(current, "1.3", name)
end
assert(not scheduled and host.seal())
SC.State = { active = true }
assert(scheduled)

function getTimestampMs() return 90 end
bus.publishRecruitment("sc-first", nil, "example.writer", "first")
bus.publishRecruitment("sc-stock")
bus.publishDeparture("sc-first", "sent_away", "example.writer")
bus.publishDeparture("sc-stock", "retired")
bus.notify("companion.died", { companion = "sc-first", at = 190 }, { cause = "zombified" })
bus.notify("companion.died", { companion = "sc-stock", at = 191 })

local actor = {}
local group = { id = "f:1", oddball = { id = "example.writer:tinker" } }
local record = { id = "sc-tinker", actor = actor, factionId = group.id, recruited = false }
local member = { actorId = record.id }
SC.Registry = { idOf = function(npc) if npc == actor then return record.id end end,
    byId = function(id) if id == record.id then return record end end }
SC.Factions = { affiliation = function() return { group = group, member = member } end }
assert(SC.Oddballs.markMet(group, "direct", actor))
assert(SC.Oddballs.markMet(group, "direct", actor))
member.actorId = "sc-other"
assert(SC.Oddballs.markMet({ id = group.id, oddball = group.oddball }, "direct", actor))
assert(SC.Oddballs.markMet({ oddball = { id = "stock_folk" } }, "direct", actor))

local success = { request = 1, source = "example.writer", key = "first", how = "walk_in",
    recruited = true, outcome = "spawned", id = "sc-first" }
local failed = { request = 2, source = "example.writer", how = "appear",
    recruited = false, outcome = "failed", reason = "spawn_interrupted" }
local invalid = {
    { request = math.huge, source = "example.writer", how = "appear", recruited = true, outcome = "spawned", id = "sc-first" },
    { request = 9, source = "example.writer", how = "radio", recruited = true, outcome = "spawned", id = "sc-first" },
    { request = 7, source = "example.writer", how = "appear", recruited = false, outcome = "failed", reason = "bogus_reason" },
    { request = 8, source = "example.writer", how = "appear", recruited = false, outcome = "failed",
        id = "sc-forged", reason = "spawn_interrupted" },
}
for _, value in ipairs(invalid) do bus.notify("spawn.finished", value) end
bus.notify("person.left", { id = "sc-first", source = "builtin", reason = "stay_ended", at = 10 })
bus.notify("person.left", { id = "sc-first", source = "example.writer", reason = "retired", at = 10 })
bus.notify("person.died", { id = { id = "sc-live" }, source = "example.writer", at = 10 })
bus.notify("spawn.finished", success)
bus.notify("spawn.finished", failed)
bus.notify("person.left", { id = "sc-visitor", key = "visitor", source = "example.writer", reason = "stay_ended", at = 110 })
bus.notify("person.left", { id = "sc-orphan", source = "example.writer", reason = "addon_missing", at = 111 })
bus.notify("person.died", { id = "sc-visitor", key = "visitor", source = "example.writer", at = 112 })
-- An add-on camp member taken prisoner; a household member who moves on (0.27.470).
bus.notify("person.left", { id = "sc-raider", source = "example.writer", reason = "captured", at = 113 })
bus.notify("person.left", { id = "sc-homebody", source = "example.writer", reason = "departed", at = 114 })
success.id, failed.reason = "sc-mutated-source", "bridge_unavailable"
bus.notify("order.changed", { companion = "sc-first", order = "example.writer:doorway",
    previous = "example.writer:perimeter", serial = 4 })
bus.notify("order.changed", { companion = "sc-stock", order = "follow", serial = 5 })
assert(#rows == 0 and #raw == 8, "API 1.3 callbacks ran inline or altered the legacy bus")
for _, payload in ipairs(raw) do
    assert(payload.source == nil and payload.key == nil and payload.cause == nil,
        "legacy lifecycle table changed shape")
end
for _ = 1, 5 do scheduled(90, 3) end
assert(#rows == 37, "lifecycle event count differs across API versions")
for name in pairs(fields) do
    assert(mutator.events.off(name) and current.events.off(name))
end
for _, name in ipairs(shared) do
    assert(old10.events.off(name) and old12.events.off(name))
    assert(bus.off(name, "verify-legacy-table"))
end
assert(old12.events.off("folk.met") and not scheduled, "last subscriber did not release the queue task")
SC_TEST_GOLDEN = table.concat(rows, "\n")
SC_TEST_REPORT = "API_PEOPLE_EVENTS_PASS rows=" .. #rows
