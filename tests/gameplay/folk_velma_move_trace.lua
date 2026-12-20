-- SPDX-License-Identifier: MIT
-- Record the same actor-level intent and Navigation.request boundary on 0.27.418 and after migration.
local SC = LivingFellows
local Velma = SC.OddballVelma
local player = { name = "player" }
local actor = {}
local group = { id = "velma-trace", standing = "Wary" }
local request, calls, loaded, reply
SC.GameplayUtil = {
    position = function(value) return value.x, value.y, value.z end,
    gridSquare = function(x, y, z)
        calls[#calls + 1] = table.concat({ "look", x, y, z }, ":")
        return loaded and { x = x, y = y, z = z } or nil
    end,
}

local navigation = {
    request = function(subject, square, movementMode, intent)
        assert(subject == actor, "navigation subject changed")
        local fields = {}
        for name in pairs(intent) do fields[#fields + 1] = name end
        table.sort(fields)
        request = table.concat({ square.x, square.y, square.z, movementMode,
            intent.action, intent.arrivalDistance, table.concat(fields, ",") }, ":")
        return reply, reply and "stub_accepted" or "stub_blocked"
    end,
}

local rows = {}
local function encode(value)
    return value == nil and "~" or tostring(value)
end

local function run(label, setup)
    local post = { x = 10, y = 12, z = setup.postZ }
    local site
    if not setup.noSite then site = { spawn = not setup.noSpawn and post or nil } end
    group.oddball = { id = setup.id or "seer_aunt_velma_crisp", site = site }
    group.standing = setup.standing or "Wary"
    actor.x, actor.y, actor.z = setup.x or 10, setup.y or 12, setup.z or 0
    if setup.missingPosition then actor.x = nil end
    SC.Navigation = not setup.noNavigation and navigation or nil
    request, calls, loaded, reply = nil, {}, not setup.unloaded, not setup.blocked
    local intent = Velma.intentFor(actor, player, setup.snapshot, group)
    local result, reason
    if intent then result, reason = Velma.update(actor, player, {}, intent, group) end
    rows[#rows + 1] = table.concat({ label, encode(intent and intent.mode),
        encode(intent and intent.priority), encode(result), encode(reason),
        encode(request), table.concat(calls, ","), encode(group.oddball.stage) }, "|")
end

run("home", {})
run("hostile_before_threat", { standing = "Hostile", snapshot = { threatCount = 3 } })
run("numeric_threat", { snapshot = { threatCount = "2" } })
run("list_threat", { snapshot = { threats = { true } } })
run("count_overrides_list", { snapshot = { threatCount = 0, threats = { true } } })
run("missing_snapshot", { snapshot = false })
run("other_story", { id = "different-folk" })
run("exact_arrival", { x = 11.5 })
run("outside_arrival", { x = 11.51 })
run("outside_arrival_diagonal", { x = 11.1, y = 13.1 })
run("same_xy_different_floor", { z = 1 })
run("explicit_floor", { z = 1, postZ = 1, x = 13 })
run("missing_position", { missingPosition = true })
run("missing_site", { noSite = true })
run("missing_post", { noSpawn = true })
run("unloaded_post", { x = 13, unloaded = true })
run("missing_nav", { x = 13, noNavigation = true })
run("nav_refusal", { x = 13, blocked = true })
run("back_to_post_after_threat", { x = 13, snapshot = { threatCount = 0 } })
SC_TEST_GOLDEN = table.concat(rows, "\n")
