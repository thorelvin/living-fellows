-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local Fenced = SC.OddballFenced
local clock, checks = 1000, 0
local function check(value, detail)
    checks = checks + 1
    assert(value, "Fenced survivor check " .. checks .. " failed: " .. detail)
end

local inside, gateExit, panelExit = { x = 0, y = 0, z = 0 }, { x = 2, y = 0, z = 0 },
    { x = 0, y = 2, z = 0 }
local walker = { class = "IsoZombie" }
function gateExit:getMovingObjects() return { walker } end
local subject = { square = inside }
local site = { fencedRescue = {} }
local layout = {}
local points = { inside, gateExit, panelExit }
local group = { id = "fence-01", oddball = { id = "fenced_rescue_otto_bryant", site = site },
    members = { { actorId = "otto" } } }
local player = {}
local moved, stopped, protected, spawned, releases, standing = nil, 0, 0, 0, 0, nil
local cleanupAvailable = true
local function gridSquare(x, y, z)
    for _, p in ipairs(points) do
        if p.x == x and p.y == y and p.z == z then return p end
    end
end

SC.Registry = { byId = function() return { actor = subject } end }
SC.GameplayUtil = {
    nowMs = function() return clock end,
    isDead = function(actor) return actor.dead == true end,
    isValidActor = function() return true end,
    position = function(tile) return tile.x, tile.y, tile.z end,
    gridSquare = gridSquare, loadedSquare = function(p) return gridSquare(p.x, p.y, p.z) end,
    squareOf = function(actor) return actor.square end,
    distance = function() return 2 end,
    canSee = function() return true end,
    stop = function(actor) assert(actor == subject) stopped = stopped + 1 moved = nil end,
    say = function(actor, line) assert(actor == subject) actor.line = line end,
    call = function(obj, method) if obj and obj[method] then return obj[method](obj), true end end,
    instanceOf = function(actor, class) return actor.class == class end,
    each = function(list, _, visitor)
        for _, actor in ipairs(list or {}) do if visitor(actor) == false then break end end
    end,
}
SC.OddballFenceSite = {
    find = function() return site end,
    resolve = function() return layout, "unloaded" end,
    contains = function(_, square) return square == inside end,
    validate = function(candidate) return candidate == site end,
}
SC.OddballFenceThreats = {
    protect = function(current, id)
        assert(current == layout and id == group.id)
        protected = protected + 1
        return true
    end,
    spawn = function(owner, current)
        assert(owner == group and current == layout)
        if owner.oddball.fenceSpawnCount == nil then
            spawned, owner.oddball.fenceSpawnCount = spawned + 3, 3
        end
        return true
    end,
    release = function(_, id)
        assert(id == group.id)
        releases = releases + 1
        return cleanupAvailable
    end,
}
SC.Navigation = {
    request = function(actor, square, mode, intent)
        assert(actor == subject and mode == "walk" and intent.requireSameSquare)
        moved = square
        return true
    end,
}
SC.Factions = { forceStanding = function(_, value) standing = value end }
SC.FactionRecruitment = { ask = function(id, by) return id == group.id and by == player end }

local function pulse()
    clock = clock + 1000
    return Fenced.pulse(group, player, clock)
end
local function update()
    local intent = Fenced.intentFor(subject, player, nil, group)
    return Fenced.update(subject, player, nil, intent, group)
end

check(Fenced.siteFor(nil, player, true) == site, "the outdoor discovery hook hands over the exact site")
check(Fenced.storyRules.acceptSite(site), "the intact layout can stage the encounter")
check(Fenced.onSpawn(group, subject) and group.oddball.stage == "trapped" and spawned == 3,
    "initial setup protects the enclosure and spawns the gate pressure once")
check(Fenced.avoidsZombieCombat(subject, group) and not Fenced.canRecruit(group) and update()
    and stopped == 1 and moved == nil, "the trapped resident holds instead of fighting into the gate")
check(pulse() and protected == 2 and spawned == 3 and group.discovered,
    "the live scene keeps its barrier and never replaces spawned zombies")
local saved = layout
layout = nil
check(not pulse() and not Fenced.canRecruit(group), "unloaded geometry cannot register a breach")
layout = saved

local gateGap = { inside = inside, outside = gateExit }
layout.opening, layout.openings = gateGap, { gateGap }
check(not Fenced.storyRules.acceptSite(site), "a dismantled gate cannot be seeded as an intact site")
check(pulse() and group.oddball.stage == "escaping" and update() and moved == nil
    and not Fenced.canRecruit(group) and releases == 0, "a cut gate with a live walker outside is not a safe exit")
walker.dead = true
check(pulse() and update() and moved == gateExit, "the resident walks through the cleared exact gate opening")
walker.dead = nil
check(pulse() and update() and moved == nil and stopped == 2, "a renewed threat interrupts the companion's approach")
layout.openings[2] = { inside = inside, outside = panelExit }
check(pulse() and update() and moved == panelExit, "a clear panel gap beats the gate still occupied by the dead")
subject.square = nil
check(not pulse() and not Fenced.canRecruit(group), "a temporarily missing actor square cannot complete the rescue")
subject.square, cleanupAvailable = panelExit, false
check(not pulse() and not Fenced.canRecruit(group), "the active scene retries cleanup before recording the rescue")
cleanupAvailable = true
check(pulse() and group.oddball.rescued and group.oddball.stage == "rescued"
    and standing == "Trusted" and releases == 2, "the survivor earns trust only after walking out and restoring barriers")
check(Fenced.canRecruit(group) and Fenced.action(group, "recruit", player), "the freed survivor can join through ordinary recruitment")
check(Fenced.onSpawn(group, subject) and spawned == 3 and protected == 2,
    "restoring a rescued survivor leaves gate pressure and physical objects alone")

local kit = { finite = function(v) return type(v) == "number" and v == v and math.abs(v) < math.huge end,
    fail = function(path) return false, path end }
check(Fenced.storyRules.validate(group.oddball, "$.oddball", kit), "the saved rescue receipt has plain valid records")
group.oddball.fenceSpawnCount = 4
check(not Fenced.storyRules.validate(group.oddball, "$.oddball", kit), "a corrupted spawn count is rejected")
print("FENCED_SURVIVOR_PASS checks=" .. checks)
