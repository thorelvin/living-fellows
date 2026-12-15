-- SPDX-License-Identifier: MIT
local actor = SC_TEST_RESCUE_ACTOR
local observeRescue = SC_TEST_OBSERVE_RESCUE
local observations = {}

local function observe(label, helper, player, allies, avoidPlayer)
    local score, target, candidates, attempts = observeRescue(helper, player, allies, avoidPlayer)
    observations[#observations + 1] = table.concat({
        label, helper.id, player and player.id or "-", table.concat(candidates, ","),
        table.concat(attempts, ","), target, tostring(score),
    }, " | ")
    return score, target
end

local function examine(label, fields, configure)
    return { label = label, assessment = fields, configure = configure }
end

local injuries = {
    examine("healthy"),
    examine("bleeding", { bleedingCount = 1 }),
    examine("open-wound", { openWounds = 2 }),
    examine("fracture-count", { needsSplint = true, unsplintedFractures = 2 }),
    examine("fracture-default-count", { needsSplint = true }),
    examine("critical-dirty", { health = 30, critical = true, needsBandageChange = true }),
    examine("critical-only", { health = 30, critical = true }),
    examine("dirty-but-stable", { needsBandageChange = true, dirtyBandages = 1 }),
    examine("downed-only", { downed = true }),
    examine("downed-bleeding", { downed = true, bleedingCount = 2 }),
    examine("dead-bleeding", { alive = false, health = 0, bleedingCount = 2 },
        function(ally) ally.dead = true end),
    examine("terminal-knox", { terminalKnox = true, critical = true, bleedingCount = 2 }),
    examine("different-care-group", { bleedingCount = 2 },
        function(ally, helper) ally.expedition = not helper.expedition end),
    examine("no-longer-allied", { bleedingCount = 2 },
        function(ally) ally.allied = false end),
    examine("unknown-relationship", { bleedingCount = 2 },
        function(ally) ally.allied, ally.unknownRelationship = false, true end),
    examine("different-follow-squad", { bleedingCount = 2 },
        function(ally) ally.group = "separate" end),
    examine("too-far-during-jog", { bleedingCount = 2 },
        function(ally) ally.x = 5 end),
    examine("other-floor-during-jog", { bleedingCount = 2 },
        function(ally) ally.z = 1 end),
    examine("blocked-route-during-jog", { bleedingCount = 2 },
        function(ally) ally.blockedRoute = true end),
    examine("assessment-error", { bleedingCount = 2 },
        function(ally) ally.assessmentError = true end),
}

local noSplint = actor("no-splint", 0)
local withSplint = actor("with-splint", 0)
withSplint.splint = true
local expedition = actor("expedition", 0)
expedition.expedition, expedition.splint = true, true
local noDressing = actor("no-dressing", 0)
noDressing.dressings = false
for _, helper in ipairs({ noSplint, withSplint, expedition, noDressing }) do
    for _, injury in ipairs(injuries) do
        for _, movement in ipairs({ "unaccompanied", "stationary", "jog" }) do
            local player
            if movement ~= "unaccompanied" then
                player = actor(movement, 2)
                player.moveMode = movement
                player.expedition = helper.expedition
            end
            local ally = actor(injury.label, 2, injury.assessment)
            ally.expedition = helper.expedition
            if injury.configure then injury.configure(ally, helper) end
            observe(injury.label, helper, player, { ally })
        end
    end
end

local tiePlayer = actor("player", 2, { bleedingCount = 1, openWounds = 1 })
local first = actor("first", 2, { bleedingCount = 2 })
local second = actor("second", 2, { bleedingCount = 2 })
local low = actor("open-wound", 2, { openWounds = 1 })
local score, target = observe("tie-player-before-allies", withSplint, tiePlayer, { first, second, low })
assert(score == 36 and target == "player", "equal-score player must win before allies")
tiePlayer.selfCare = true
score, target = observe("player-self-care", withSplint, tiePlayer, { first, second, low })
assert(score == 36 and target == "first", "equal-score allies must keep snapshot order")
tiePlayer.selfCare = false
first.unavailable = true
score, target = observe("avoid-player-unavailable-first", withSplint, tiePlayer, { first, second, low }, true)
assert(score == 36 and target == "second", "skip an unavailable casualty without losing the next one")
tiePlayer.unavailable = true
observe("ties-fall-through-unavailable", withSplint, tiePlayer, { first, second, low })
observe("no-dressings", noDressing, tiePlayer, { first, second, low })

local jogging = actor("jogging", 4, { bleedingCount = 2 })
jogging.moveMode = "jog"
observe("jogging-player-out-of-reach", withSplint, jogging, { second })
jogging.x = 3
observe("jogging-player-next-to-helper", withSplint, jogging, { second })

local casualty = actor("changed-in-frame", 2)
score = observe("in-frame-healthy", withSplint, nil, { casualty })
assert(score == 0)
casualty.assessment.bleedingCount = 1
score, target = observe("in-frame-bleeding", withSplint, nil, { casualty })
assert(score == 18 and target == "changed-in-frame", "the next assessment must see new bleeding")
casualty.assessment = { alive = true, health = 100, needsSplint = true }
score = observe("in-frame-fracture-no-splint", noSplint, nil, { casualty })
assert(score == 0)
noSplint.splint = true
score, target = observe("in-frame-fracture-equipped", noSplint, nil, { casualty })
assert(score == 25 and target == "changed-in-frame", "the helper can now use the splint")

SC_TEST_GOLDEN = table.concat(observations, "\n")
SC_TEST_REPORT = "RESCUE_MATRIX_PASS rows=" .. #observations
