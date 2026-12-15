-- SPDX-License-Identifier: MIT
SC_TEST_LOCAL_CAPTURES = { ["SCDecision.lua"] = "rescueNeed" }

function SC_TEST_OBSERVE_RESCUE(helper, player, allies, avoidPlayer)
    local SC = LivingFellows
    local rescueNeed = assert(SC_TEST_CAPTURED_LOCALS.SCDecision.rescueNeed)
    local utility, medical = SC.GameplayUtil, SC.Medical
    local factions, expedition, commands = SC.Factions, SC.Expedition, SC.Commands
    local position, navigation = SC.Positioning, SC.Navigation
    local sort, specificPlayer = table.sort, getSpecificPlayer
    local counts = { allies = 0, careGroup = 0, travel = 0, assessed = 0, routes = 0 }
    local candidates, attempts, rows = {}, {}, {}
    local badAssessmentArgs = false

    SC.GameplayUtil = setmetatable({
        nativeHealth = function(actor) return actor.assessment.health end,
        isDead = function(actor) return actor.dead == true end,
        distance = function(a, b) return math.abs(a.x - b.x) end,
        sameFloor = function(a, b) return a.z == b.z end,
        squareOf = function(actor) return actor end,
        squareKey = function(actor) return actor.id end,
    }, { __index = utility })
    SC.Medical = setmetatable({
        assessCached = function(actor, runtime, age)
            if actor ~= player then counts.assessed = counts.assessed + 1 end
            if runtime ~= nil or age ~= 500 then badAssessmentArgs = true end
            if actor.assessmentError then error("test assessment failure") end
            return actor.assessment
        end,
        hasSplint = function(actor) return actor.splint == true end,
        canTreatPatient = function(actor, patient)
            assert(actor == helper)
            attempts[#attempts + 1] = patient.id
            return not patient.unavailable and (actor.dressings ~= false
                or actor.splint == true and patient.assessment.needsSplint == true)
        end,
        playerSelfCareActive = function(actor) return actor.selfCare == true end,
        sameCareGroup = function(actor, patient)
            if patient ~= player then counts.careGroup = counts.careGroup + 1 end
            return medical.sameCareGroup(actor, patient)
        end,
        travelRescueEligible = function(actor, patient, leader)
            if patient ~= player then counts.travel = counts.travel + 1 end
            return medical.travelRescueEligible(actor, patient, leader)
        end,
    }, { __index = medical })
    SC.Factions = {
        areAlliesBetween = function(actor, patient, leader)
            counts.allies = counts.allies + 1
            assert(actor == helper and leader == player)
            return patient.allied ~= false
        end,
    }
    SC.Expedition = { isMember = function(actor) return actor.expedition == true end }
    SC.Commands = {
        peek = function(actor)
            return { order = actor.order or "follow", recruited = true, group = actor.group or "camp" }
        end,
    }
    SC.Positioning = { playerMoveMode = function(actor) return actor.moveMode end }
    SC.Navigation = {
        _fastOpenRouteForRequest = function(_, patient)
            counts.routes = counts.routes + 1
            if not patient.blockedRoute then return {} end
        end,
    }
    getSpecificPlayer = function(index) if index == 0 then return player end end

    for i, ally in ipairs(allies) do
        rows[i] = { actor = ally, relationship = ally.unknownRelationship ~= true and "party_ally" or nil }
    end
    -- Observe the selector's actual candidate order and scores before treatment
    -- capability can skip a casualty. The comparator remains production code.
    table.sort = function(values, compare)
        sort(values, compare)
        for i, candidate in ipairs(values) do
            candidates[i] = candidate.target.id .. ":" .. tostring(candidate.score)
        end
    end
    local score, target = rescueNeed(helper, player, { allies = rows }, avoidPlayer)
    SC.GameplayUtil, SC.Medical = utility, medical
    SC.Factions, SC.Expedition, SC.Commands = factions, expedition, commands
    SC.Positioning, SC.Navigation = position, navigation
    table.sort, getSpecificPlayer = sort, specificPlayer
    assert(not badAssessmentArgs, "rescue assessments must use the 500 ms cache and no runtime")
    return score, target and target.id or "-", candidates, attempts, counts
end

function SC_TEST_RESCUE_ACTOR(id, x, assessment)
    local result = { health = 100, alive = true }
    for key, value in pairs(assessment or {}) do result[key] = value end
    return { id = id, x = x, z = 0, assessment = result }
end
