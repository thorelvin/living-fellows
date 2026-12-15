-- SPDX-License-Identifier: MIT
-- The actual relationship collector, with deterministic native roster adapters.
local SC = LivingFellows
local F, U = SC.Factions, SC.GameplayUtil
local collect = assert(SC.Senses._collectRelationshipsForTests)
local rows = {}
local originalRelationship, originalAffiliation = F.relationshipBetween, F.affiliation

local function fresh(name)
    local f = SC_TEST_ALLEGIANCE_FIXTURE()
    local living = {}
    SC.Registry.livingFor = function() return living end
    f.player.square = { x = 0, y = 0, z = 0 }
    local function add(label, x, recruited, group, flags)
        local actor, record = f.actor(name .. "/" .. label, recruited ~= false, x, group, flags)
        actor.square = { x = x, y = 0, z = 0 }
        living[#living + 1] = actor
        return actor, record
    end
    return f, living, add, add("observer", 0)
end

local function pack(list)
    local fields = {}
    for _, row in ipairs(list) do
        local square = row.square
        fields[#fields + 1] = table.concat({
            row.id, row.relationship, square.x, square.y, square.z, row.distanceSq, row.health,
        }, ":")
    end
    return table.concat(fields, ",")
end

local function observe(label, observer, player, contacts)
    local allies, protected, external = collect(observer, player, contacts, 10000)
    rows[#rows + 1] = table.concat({
        label, pack(allies), pack(protected), external and external.id or "-",
    }, "|")
    return allies, protected, external
end

local sourceReads, sourceChecks, targetChecks
do
    local f, _, add, source = fresh("party")
    for i = 1, 15 do add("ally" .. i, i) end
    local byId = SC.Registry.byId
    local owns = SC.StayWithMeAdapter.owns
    sourceReads, sourceChecks, targetChecks = 0, 0, 0
    SC.Registry.byId = function(id)
        if id == source.id then sourceReads = sourceReads + 1 end
        return byId(id)
    end
    SC.StayWithMeAdapter.owns = function(actor)
        if actor == source then sourceChecks = sourceChecks + 1
        else targetChecks = targetChecks + 1 end
        return owns(actor)
    end
    SC_TEST_ALLEGIANCE_FACT_CALLS = 0
    local allies, protected = observe("sixteen_party", source, f.player)
    assert(#allies == 15 and #protected == 15 and #f.roster == 16)
    assert(SC_TEST_ALLEGIANCE_FACT_CALLS == 0 and targetChecks == 15)
end

do
    local f, living, add, source = fresh("mixed")
    local plain = add("plain", 1)
    local tied = add("tied", 1)
    local dead = add("dead", 0)
    dead.dead = true
    local missing = add("missing_square", 0)
    missing.square = nil
    local household = f.group("relations-household")
    local hostileGroup = f.group("relations-hostile", nil, "Hostile")
    local neutral = add("neutral", 4, false, household)
    add("hostile", 5, false, hostileGroup)
    local swm = add("swm", 6)
    swm.shell = "swm"
    local bandit = add("hostile_bandit", 7)
    bandit.shell, bandit.hostile = "bandits", true
    local hibernated = add("hibernated_membership", 8, true, hostileGroup, { hibernated = true })
    living[#living + 1] = f.player
    f.reset(10, source)
    local function external(label, x, hostile)
        return { id = label, x = x, y = 0, z = 0, health = 90, square = { x = x, y = 0, z = 0 },
            shell = "bandits", hostile = hostile == true }
    end
    local seen = external("external_visible", 3, true)
    local muted = external("external_hidden", 2, true)
    muted.hidden = true
    local expired = external("external_expired", 1)
    local protectedContact = external("external_protected", 12)
    local contacts = { [seen] = 9990, [muted] = 9990, [expired] = 4000, [protectedContact] = 9990 }
    local allies, protected, threat = observe("mixed_with_player_and_contacts", source, f.player, contacts)
    assert(#allies == 4 and allies[2].actor == plain and allies[3].actor == tied
        and allies[4].actor == hibernated)
    assert(#protected == 7 and protected[4].actor == neutral and protected[5].actor == swm
        and protected[7].actor == protectedContact, pack(protected))
    assert(threat and threat.actor == seen and contacts[expired] == nil)
    local hostile, ceasefire, effects = f.effects(source)
    assert(hostile == "false" and ceasefire == "true")
    rows[#rows + 1] = "player_conflict_effects|" .. effects
    observe("implicit_player", source, nil)
end

do
    local f, _, add, source = fresh("affiliation")
    local ordinary = add("ordinary", 2)
    local changed = add("changed", 1)
    local group = f.group("replacement-hostile", nil, "Hostile")
    F.affiliation = function(actor)
        if actor == changed then return { factionId = group.id, group = group } end
        return originalAffiliation(actor)
    end
    local allies = observe("affiliation_override", source, f.player)
    assert(#allies == 1 and allies[1].actor == ordinary)
    F.affiliation = originalAffiliation
end

do
    local f, _, add, source = fresh("mid_scan")
    local original = add("before_override", 1)
    local sentinel = add("installs_override", 2)
    local normal = add("normal", 3)
    local failed = add("throws", 4)
    local invalid = add("invalid_return", 5)
    local validActor, seen = U.isValidActor, {}
    U.isValidActor = function(actor)
        if actor == sentinel then
            F.relationshipBetween = function(observer, candidate, player, ...)
                assert(observer == source and player == f.player and select("#", ...) == 0)
                seen[#seen + 1] = candidate.id
                if candidate == sentinel then return "hostile" end
                if candidate == failed then error("test callback failure") end
                if candidate == invalid then return {} end
                return originalRelationship(observer, candidate, player)
            end
        end
        return validActor(actor)
    end
    local allies, protected = observe("override_installed_mid_roster", source, f.player)
    assert(#allies == 2 and #protected == 2 and allies[1].actor == original and allies[2].actor == normal)
    assert(#seen == 4 and seen[1] == sentinel.id and seen[4] == invalid.id)
    rows[#rows + 1] = "override_call_order|" .. table.concat(seen, ",")
    F.relationshipBetween, U.isValidActor = originalRelationship, validActor
end

do
    local f, _, add, source = fresh("foreign")
    local first = add("ordinary_before", 1)
    local contact = add("external_changes_affiliation", 2, false)
    local last = add("ordinary_after", 3)
    contact.shell = "bandits"
    local group = f.group("observer-changed-hostile", nil, "Hostile")
    SC.BanditsAdapter.relationship = function(candidate)
        if candidate == contact then
            f.members[source.id] = { groupId = group.id, member = { hibernated = false } }
        end
        return "neutral"
    end
    local allies, protected = observe("foreign_hook_changes_observer", source, f.player)
    assert(#allies == 1 and allies[1].actor == first and #protected == 2 and protected[2].actor == contact, pack(protected))
    assert(F.relationshipBetween(source, last, f.player) == "hostile")
end

assert(sourceReads == 1 and sourceChecks == 1,
    "verify the plain observer once per roster, got " .. sourceReads .. " record reads and "
        .. sourceChecks .. " ownership checks")

SC_TEST_GOLDEN = table.concat(rows, "\n")
SC_TEST_REPORT = "PERCEPTION_ALLY_MIX_PASS rows=" .. #rows
    .. " observer_record_reads=" .. sourceReads .. " observer_external_checks=" .. sourceChecks
    .. " target_external_checks=" .. targetChecks
