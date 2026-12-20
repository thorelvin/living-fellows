-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local factions = SC_TEST_CAPTURED_LOCALS.SCFactions
local actor = {}
local player = {}
local day = 20
local function group(id)
    local value = {
        id = id,
        name = id,
        lifecycle = "settled",
        lastInteractionDay = 7,
        location = { coordinates = { x = 101, y = 103, z = 0 } },
    }
    factions.groups[id] = value
    return value
end

local gameTime = { getWorldAgeHours = function() return day * 24 end }
function getGameTime() return gameTime end
SC.Registry = {
    byId = function(id)
        assert(id == "velma-actor")
        return { actor = actor }
    end,
}
SC.GameplayUtil.isValidActor = function(value) return value == actor end
SC.GameplayUtil.distance = function() return 1 end
SC.GameplayUtil.canSee = function(viewer, subject) return viewer == player and subject == actor end
local emitted = 0
SC.Dialogue = { emitResolved = function(speaker, topic)
    assert(speaker == actor and topic == "folk.seer_aunt_velma_crisp.greet")
    emitted = emitted + 1
    return true
end }

local streetCalls = 0
local streetApi = {}
factions.streetLookup.api = streetApi
SCBridge = { nearestStreet = function(api, x, y)
    assert(api == streetApi and x == 101 and y == 103)
    streetCalls = streetCalls + 1
    return "Oak Trace\t2.0\t101.0\t101.0"
end }

local velma = group("folk-meeting-velma")
velma.oddball = { id = "seer_aunt_velma_crisp" }
velma.members = { { actorId = "velma-actor" } }
assert(SC.OddballVelma.pulse(velma, player))
assert(velma.discovered == true and velma.oddball.greeted == true and emitted == 1)
assert(velma.lastInteractionDay == 7, "Velma direct meeting changed lastInteractionDay")
assert(velma.location.nearestStreet == nil and velma.location.streetLookupComplete == nil
    and streetCalls == 0, "Velma direct meeting changed street data")
assert(SC.OddballVelma.pulse(velma, player) and emitted == 1, "Velma repeated her first greeting")

local recorded = group("folk-meeting-faction")
assert(SC.Oddballs.markMet(recorded, "faction"))
assert(recorded.discovered == true and recorded.lastInteractionDay == day,
    "Faction-backed meeting did not record the discovery day")
local street = recorded.location.nearestStreet
assert(street and street.name == "Oak Trace" and recorded.location.streetLookupComplete == true
    and streetCalls == 1, "Faction-backed meeting did not record the nearest street")
day = day + 1
assert(SC.Oddballs.markMet(recorded, "faction"))
assert(recorded.lastInteractionDay == day and recorded.location.nearestStreet == street and streetCalls == 1,
    "Repeated faction-backed meeting did not refresh the day with the cached street")

local departed = group("folk-meeting-departed")
departed.lifecycle = "departed"
local met, reason = SC.Oddballs.markMet(departed, "faction")
assert(met == false and reason == "faction_unavailable")
assert(departed.discovered == nil and departed.lastInteractionDay == 7 and streetCalls == 1)

SC.Factions = nil
assert(SC.Oddballs.markMet(departed, "faction") == false and departed.discovered == nil)
assert(SC.Oddballs.markMet(departed, "direct") and departed.discovered == true
    and departed.lastInteractionDay == 7 and streetCalls == 1)

SC_TEST_REPORT = "FOLK_MEETING_PASS direct=faction_fields_untouched faction=day_and_cached_street refusal=preserved"
