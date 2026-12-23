-- SPDX-License-Identifier: MIT
-- API 1.4 lf.people.leave reaches the real independent-survivor routine: a
-- stranger told to leave walks away from the player as LF's refugees do, and
-- takes cover first when there is danger. The walk away itself is native and
-- is proven by the live -EncounterProbe.
local SC, f = LivingFellows, LivingFellows.TestFixture
local check = f.check
local visitor = f.actor("essential-leaver", 8, 1, { recruited = false })
f.registry[visitor.id] = visitor
local savedStrangers, savedCaptivity, savedScavenge = SC.PeopleStrangers, SC.BanditCaptivity, SC.Encounter.tryScavenge
local leaving, walks = true, {}
SC.PeopleStrangers = setmetatable({ isLeaving = function(actor) return leaving and actor == visitor end },
    { __index = savedStrangers })
SC.BanditCaptivity = setmetatable({
    isPrisoner = function() return false end,
    walkAway = function(actor, player, action)
        walks[#walks + 1] = { actor = actor, player = player, action = action }
        return true, "walking_away"
    end,
}, { __index = savedCaptivity })
SC.Encounter.tryScavenge = function() return false, "nothing_nearby" end

local ok, reason = SC.Encounter.update(visitor, f.player, {})
check(ok == true and reason == "walking_away" and #walks == 1 and walks[1].actor == visitor
    and walks[1].player == f.player and walks[1].action == "person_leave",
    "a stranger told to leave walks away from the player: " .. tostring(reason))

local runtime = { senses = { current = { threatCount = 1, immediateCount = 0 } } }
ok, reason = SC.Encounter.update(visitor, f.player, runtime)
check(#walks == 1 and reason ~= "walking_away", "with danger near they take cover first: " .. tostring(reason))

leaving = false
ok, reason = SC.Encounter.update(visitor, f.player, {})
check(#walks == 1 and reason ~= "walking_away", "anyone else keeps their own routine: " .. tostring(reason))

SC.PeopleStrangers, SC.BanditCaptivity, SC.Encounter.tryScavenge = savedStrangers, savedCaptivity, savedScavenge
print("BEHAVIOUR_STRANGER_LEAVE_PASS checks=" .. tostring(f.checks()))
