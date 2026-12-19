-- SPDX-License-Identifier: MIT

SC_TEST_LOCAL_CAPTURES = {
    ["SCFactions.lua"] = "groups membersByActorId allegianceFacts",
}
SC_TEST_LOCAL_WRAPPERS = {
    ["SCFactions.lua"] = "allegianceFacts",
}

SC_TEST_ALLEGIANCE_FACT_CALLS = 0
function SC_TEST_WRAP_LOCAL(module, name, original)
    assert(module == "SCFactions" and name == "allegianceFacts")
    return function(...)
        SC_TEST_ALLEGIANCE_FACT_CALLS = SC_TEST_ALLEGIANCE_FACT_CALLS + 1
        return original(...)
    end
end

function SC_TEST_ALLEGIANCE_FIXTURE()
    local SC = LivingFellows
    local captured = SC_TEST_CAPTURED_LOCALS.SCFactions
    local records, roster, states, trace = {}, {}, {}, {}
    local player = { id = "player", x = 0, y = 0, z = 0, health = 100 }
    function getPlayer() return player end
    SC.Registry = {
        byId = function(id) return records[id] end,
        idOf = function(subject) return subject.id end,
        snapshot = function() return roster end,
    }
    SC.provideRole("orders", "Commands")
    SC.Commands = {
        peek = function(subject)
            trace[#trace + 1] = "peek:" .. subject.id
            return states[subject]
        end,
        peekExisting = function(subject)
            trace[#trace + 1] = "peek-existing:" .. subject.id
            return states[subject]
        end,
        persist = function(subject) trace[#trace + 1] = "persist:" .. subject.id end,
    }
    SC.Relationship = {
        noteEvent = function(_, event, detail)
            trace[#trace + 1] = "event:" .. event .. ":" .. tostring(detail.stress)
        end,
    }
    SC.Dialogue = {
        say = function(subject, line) trace[#trace + 1] = "speech:" .. subject.id .. ":" .. line end,
    }
    SC.provideRole("externalFollowerOwnership", "StayWithMeAdapter")
    SC.StayWithMeAdapter = { owns = function(subject) return subject and subject.shell == "swm" end }
    SC.provideRole("hostileNpcOwnership", "BanditsAdapter")
    SC.BanditsAdapter = {
        owns = function(subject) return subject and subject.shell == "bandits" end,
        relationship = function(subject) return subject.hostile and "hostile" or "neutral" end,
    }
    SC.provideRole("externalNpcRecognition", "ALifeAdapter")
    SC.ALifeAdapter = {
        owns = function(subject) return subject and subject.shell == "alife" end,
        relationship = function(subject) return subject.hostile and "hostile" or "neutral" end,
    }
    local utility = SC.GameplayUtil
    utility.nativeHealth = function(subject) return subject.health end
    utility.isDead = function(subject) return subject.dead == true or subject.health <= 0 end
    utility.canSee = function(_, subject) return subject.hidden ~= true end
    utility.stop = function(subject) trace[#trace + 1] = "stop:" .. subject.id end

    local fixture = {
        player = player, records = records, roster = roster,
        groups = captured.groups, members = captured.membersByActorId,
        facts = captured.allegianceFacts,
    }
    function fixture.actor(id, recruited, x, group, memberFlags, keepFactionId)
        local actor = { id = id, x = x or 1, y = 0, z = 0, health = 100 }
        function actor:isDead() return self.dead == true end
        local record = { id = id, actor = actor, recruited = recruited, runtime = {} }
        records[id] = record
        roster[#roster + 1] = record
        if group then
            local member = memberFlags or {}
            member.key, member.actorId, member.alive = id, id, true
            group.members[#group.members + 1] = member
            captured.membersByActorId[id] = { groupId = group.id, member = member }
            if keepFactionId then record.factionId = group.id end
        end
        return actor, record
    end
    function fixture.group(id, archetype, standing, lifecycle, engagement)
        local group = {
            id = id, archetype = archetype or "barricaded_household", standing = standing or "Tolerated",
            lifecycle = lifecycle or "settled", bandit = engagement and { engagement = engagement } or nil,
            members = {}, house = { anchor = { x = 0, y = 0, z = 0 } },
        }
        captured.groups[id] = group
        return group
    end
    function fixture.reset(health, conflictActor, fightToDeath)
        player.health = health
        states, trace = {}, {}
        if conflictActor then
            states[conflictActor] = {
                care = { playerHostile = true, playerCeasefire = false, playerFightToDeath = fightToDeath },
            }
        end
    end
    function fixture.effects(subject)
        local state = states[subject]
        return state and tostring(state.care.playerHostile) or "-",
            state and tostring(state.care.playerCeasefire) or "-",
            #trace > 0 and table.concat(trace, ",") or "-"
    end
    return fixture
end
