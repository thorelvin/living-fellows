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
local machete = { kind = "Base.Machete" }
local subject = { square = inside, inventory = { machete } }
local profanity, speechCount = true, 0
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
    config = function() return profanity end,
    inventory = function(actor) return actor.inventory end,
    inventoryItemsDeep = function(items) return items end,
    itemType = function(item) return item.kind end,
    stop = function(actor) assert(actor == subject) stopped = stopped + 1 moved = nil end,
    say = function(actor, line)
        assert(actor == subject)
        local words = 0
        for _ in string.gmatch(line, "%S+") do words = words + 1 end
        assert(words <= 18, "Otto line exceeds the speech budget")
        actor.line, speechCount = line, speechCount + 1
        return true
    end,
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
local function hasChoice(id)
    for _, choice in ipairs(Fenced.menuOptions(group, player)) do
        if choice.id == id and choice.enabled then return true end
    end
    return false
end

check(Fenced.siteFor(nil, player, true) == site, "the outdoor discovery hook hands over the exact site")
check(Fenced.storyRules.acceptSite(site), "the intact layout can stage the encounter")
check(Fenced.onSpawn(group, subject) and group.oddball.stage == "trapped" and spawned == 3,
    "initial setup protects the enclosure and spawns the gate pressure once")
check(Fenced.avoidsZombieCombat(subject, group) and not Fenced.canRecruit(group) and update()
    and stopped == 1 and moved == nil, "the trapped resident holds instead of fighting into the gate")
check(pulse() and protected == 2 and spawned == 3 and group.discovered,
    "the live scene keeps its barrier and never replaces spawned zombies")
check(speechCount == 1 and subject.line == "Otto Bryant. The gate's locked. Take a panel down where they can't reach you.",
    "Otto introduces himself and calls out the locked gate on first sight")
check(Fenced.pulse(group, player, clock) and speechCount == 1,
    "the same sighting cannot repeat an automatic line")
check(hasChoice("ask_fence") and hasChoice("ask_work") and hasChoice("ask_machete")
    and not hasChoice("ask_next") and not hasChoice("recruit"),
    "the trapped Talk menu exposes the actionable and relevant questions")
check(Fenced.action(group, "ask_fence", player)
    and subject.line == "There's no key on me. Take down a panel away from the gate, or cut the gate loose.",
    "the first fence answer explains both ways of freeing Otto")
check(Fenced.action(group, "ask_fence", player)
    and subject.line == "I can't climb this damn fence with them underneath me. Give me a gap.",
    "a repeated question gets the next rough variant")
check(Fenced.action(group, "ask_fence", player)
    and subject.line == "The latch caught behind me. I oiled it every Monday. It didn't even make a sound.",
    "Otto explains how familiar maintenance work trapped him")
profanity, group.oddball.lines.gate = false, 1
check(Fenced.action(group, "ask_fence", player)
    and subject.line == "I can't climb this fence with them underneath me. Give me a gap.",
    "a saved line index gets its clean twin when profanity is disabled")
check(Fenced.action(group, "ask_work", player) and subject.line:find("County grounds crew", 1, true),
    "Otto can explain his grounds work")
check(Fenced.action(group, "ask_machete", player) and subject.line:find("for briars", 1, true),
    "Otto explains what he carried the machete for")
subject.inventory = {}
check(not hasChoice("ask_machete") and not Fenced.action(group, "ask_machete", player),
    "a missing machete removes the topic and invalidates a stale menu")
subject.inventory = { machete }
local saved = layout
layout = nil
check(not pulse() and not Fenced.canRecruit(group), "unloaded geometry cannot register a breach")
layout = saved

local gateGap = { inside = inside, outside = gateExit }
layout.opening, layout.openings = gateGap, { gateGap }
check(not Fenced.storyRules.acceptSite(site), "a dismantled gate cannot be seeded as an intact site")
local beforeBreachSpeech = speechCount
check(pulse() and group.oddball.stage == "escaping" and update() and moved == nil
    and not Fenced.canRecruit(group) and releases == 0, "a cut gate with a live walker outside is not a safe exit")
check(speechCount == beforeBreachSpeech, "an immediate breach respects the automatic callout cooldown")
check(Fenced.action(group, "ask_fence", player)
    and subject.line == "Can't use it yet. One of them is right by the gap.",
    "a manual question hears the blocked-gap clean line without waiting for the cooldown")
clock = clock + 12000
beforeBreachSpeech = speechCount
check(pulse() and group.oddball.warnedGap and speechCount == beforeBreachSpeech + 1
    and subject.line == "Can't use it yet. One of them is right by the gap.",
    "a blocked gap issues exactly one warning after the cooldown")
clock = clock + 12000
check(pulse() and speechCount == beforeBreachSpeech + 1, "waiting at the same blocked gap does not spam a warning")
walker.dead = true
check(pulse() and update() and moved == gateExit, "the resident walks through the cleared exact gate opening")
check(Fenced.action(group, "ask_fence", player)
    and subject.line == "That's clear enough. Give me room to get through.",
    "an unblocked opening gets a different answer")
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
check(subject.line == "I was counting fence posts to stay calm. Glad I don't have to count them again.",
    "Otto has a line for physically making it outside")
check(hasChoice("ask_next") and hasChoice("ask_work") and hasChoice("ask_machete")
    and hasChoice("recruit") and not hasChoice("ask_fence"),
    "after rescue, Otto can discuss next steps and be recruited")
check(Fenced.action(group, "ask_next", player) and subject.line:find("Could use company", 1, true),
    "Otto gives his own answer about coming along and helping at camp")
check(Fenced.canRecruit(group) and Fenced.action(group, "recruit", player), "the freed survivor can join through ordinary recruitment")
check(Fenced.onSpawn(group, subject) and spawned == 3 and protected == 2,
    "restoring a rescued survivor leaves gate pressure and physical objects alone")

local kit = { finite = function(v) return type(v) == "number" and v == v and math.abs(v) < math.huge end,
    fail = function(path) return false, path end }
check(Fenced.storyRules.validate(group.oddball, "$.oddball", kit), "the saved rescue receipt has plain valid records")
group.oddball.warnedGap = "not a boolean"
check(not Fenced.storyRules.validate(group.oddball, "$.oddball", kit), "a corrupted gap warning flag is rejected")
group.oddball.warnedGap = nil
check(Fenced.storyRules.validate(group.oddball, "$.oddball", kit), "an older receipt can omit the gap warning flag")
group.oddball.fenceSpawnCount = 4
check(not Fenced.storyRules.validate(group.oddball, "$.oddball", kit), "a corrupted spawn count is rejected")
print("FENCED_SURVIVOR_PASS checks=" .. checks)
