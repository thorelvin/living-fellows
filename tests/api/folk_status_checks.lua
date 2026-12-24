-- SPDX-License-Identifier: MIT
-- API 1.4 lf.folk.get over the real Folk records (0.27.464), through the
-- add-on kit's install, removal and reinstall: every state, the ending a
-- joined companion's departure or death writes, the add-on's own stage
-- after Living Fellows retires the story, and an add-on Folk's first
-- creation (background, relationship, skills).
local SC = LivingFellows
local Factions, Recruitment, Commands, Oddballs = SC.Factions, SC.FactionRecruitment, SC.Commands, SC.Oddballs
local phase, fixture = SC_ADDON_KIT_PHASE, FolkStatusFixture
local prefix = "fixture.folk-status:"
local checkpoint = "SC_TEST_Q6A_FOLK_STATUS"
local checks = 0

-- The kit forwards only the API's own log prefix, so a failure prints its
-- message there before it stops the boot.
local function check(value, message)
    if not value then print("[LivingFellows/api] FOLK_STATUS_FAIL " .. tostring(message)) end
    assert(value, message)
    checks = checks + 1
end

local function save()
    local accepted, why = SC.Persistence.save()
    assert(accepted, tostring(why))
end

-- One lf.folk.get answer; person and companion must be absent unless named.
local function expect(name, state, fields)
    fields = fields or {}
    local value, reason = fixture.handle.folk.get(name)
    check(value ~= nil, name .. ": " .. tostring(reason))
    check(value.folk == prefix .. name and value.state == state,
        name .. ": state " .. tostring(value.state) .. ", expected " .. state)
    for key, expected in pairs(fields) do
        check(value[key] == expected,
            name .. "." .. key .. " = " .. tostring(value[key]) .. ", expected " .. tostring(expected))
    end
    for _, key in ipairs({ "person", "companion" }) do
        if fields[key] == nil then check(value[key] == nil, name .. " has an unexpected " .. key) end
    end
    return value
end

local function unreadable(name)
    local value, reason = fixture.handle.folk.get(name)
    check(value == nil and reason == "folk_not_found", tostring(name) .. " must be unreadable")
end

local function groups()
    local ids = assert(ModData.get(checkpoint), "the installed phase saved no checkpoint")
    local found = {}
    for name, id in pairs(ids) do found[name] = assert(Factions.group(id), name .. " group missing") end
    return found
end

if phase == "removed" then
    -- The add-on is gone: its stranger walks off (the ending the missing
    -- add-on pulse writes), and a joined companion leaves the player.
    local saved = groups()
    check(Oddballs.isMissingAddon(saved.wanderer), "the wanderer's add-on is missing")
    local retired, why = Factions.retireOddballMembers(saved.wanderer, "addon_missing")
    check(retired == true, "the wanderer walks off: " .. tostring(why))
    SC.Lifecycle.publishDeparture("sc-q6a-absent", "sent_away", nil, prefix .. "absent")
    save()
    SC_ADDON_HARNESS_REPORT = "API_FOLK_STATUS_REMOVED_PASS checks=" .. checks
    return
end

check(fixture and fixture.handle.isActive(), "the real add-on did not start")

if phase == "restored" then
    local saved = groups()
    check(not Oddballs.isMissingAddon(saved.wanderer), "the add-on is back")
    expect("ghost", "waiting", { met = false, stage = "unmet" })
    expect("start", "waiting", { met = false })
    expect("wanderer", "left", { met = true, stage = "asked_for_water" })
    expect("keeper", "left", { companion = "sc-q6a-keeper", stage = "trusted", met = true })
    expect("mourned", "dead", { companion = "sc-q6a-mourned", met = true })
    expect("fallen", "dead", { met = true })
    expect("loyal", "recruited", { companion = "sc-q6a-loyal", stage = "settled_in", met = true })
    expect("absent", "left", { companion = "sc-q6a-absent", met = true })
    expect("faded", "dead", { companion = "sc-q6a-faded", met = true })
    unreadable("sleeping_it_off")
    unreadable("nobody")
    SC_ADDON_HARNESS_REPORT = "API_FOLK_STATUS_REINSTALL_PASS checks=" .. checks
    return
end

-- Installed.
local U = SC.GameplayUtil
local point = { x = 100, y = 100, z = 0 }
local tile = { x = point.x, y = point.y, z = point.z }
function tile:getRoom() return nil end
local player = { x = 101, y = 100, z = 0, square = tile }
function getGameTime()
    return { getWorldAgeHours = function() return 80 end, getTimeOfDay = function() return 8 end }
end
U.canSee = function() return true end
U.gridSquare = function() return tile end
U.isClearActorSpawnSquare = function(square) return square == tile end
U.say = function() return true end
SC.Config._setForTests("factionRecruitmentEnabled", true)
local canRecruit = Oddballs.canRecruit
-- The 1.3 recruitment-person rule needs a live actor; it has its own tests.
Oddballs.canRecruit = function(group)
    local story = group and group.oddball
    if story and string.sub(story.id, 1, #prefix) == prefix then return true end
    return canRecruit(group)
end

local records = {}
local byId, idOf = SC.Registry.byId, SC.Registry.idOf
SC.Registry.byId = function(id) return records[id] or byId(id) end
SC.Registry.idOf = function(actor) return type(actor) == "table" and actor.id or idOf(actor) end

local function actorFor(id)
    local data = { SC_Id = id }
    local actor = { x = point.x, y = point.y, z = point.z, square = tile, id = id }
    function actor:getModData() return data end
    records[id] = { id = id, actor = actor, recruited = false }
    return records[id]
end

-- First creation: the background, relationship and skills of "start" reach
-- the spawn profile; a plain Folk's and a restored member's do not.
local member = { key = "member-1", role = "member", identity = { forename = "Lowell", surname = "Embry" } }
local fresh = Factions._profileForTests({ id = "q6a-start", archetype = "oddball_resident",
    oddball = { id = prefix .. "start" } }, member, nil)
check(fresh.background and fresh.background.profession == "carpenter", "the profile carries the background")
check(fresh.state.personality and fresh.state.personality.trust == 30 and fresh.state.personality.bond == 12
    and fresh.state.order.current == "faction_duty", "the profile carries trust and bond beside the duty order")
local applied, persistence = {}, SC.Persistence
local applySkills = persistence.applySkills
persistence.applySkills = function(actor, skills)
    applied[#applied + 1] = { actor = actor, skills = skills }
    return true
end
local fakeActor = { getModData = function() return {} end }
local ok, why = fresh.initialize(fakeActor, {})
check(ok == true and #applied == 1 and applied[1].actor == fakeActor and #applied[1].skills == 2
    and applied[1].skills[1].id == "Doctor" and applied[1].skills[1].level == 2
    and applied[1].skills[2].id == "Woodwork" and applied[1].skills[2].level == 4,
    "initialize sets the authored skill levels: " .. tostring(why))
persistence.applySkills = function() return false, "fixture refusal" end
ok, why = fresh.initialize(fakeActor, {})
check(ok == false and why == "folk_skills_unavailable", "a refused skill write fails the creation")
persistence.applySkills = function(actor, skills)
    applied[#applied + 1] = { actor = actor, skills = skills }
    return true
end
local plain = Factions._profileForTests({ id = "q6a-ghost", archetype = "oddball_resident",
    oddball = { id = prefix .. "ghost" } }, member, nil)
check(plain.background == nil and plain.state.personality == nil, "a plain Folk keeps a random background")
check(plain.initialize(fakeActor, {}) == true and #applied == 1, "a plain Folk sets no skills")
local restore = persistence.initializeRestoredActor
persistence.initializeRestoredActor = function() return true end
local woken = Factions._profileForTests({ id = "q6a-start", archetype = "oddball_resident",
    oddball = { id = prefix .. "start" } }, member, { id = "sc-q6a-start", identity = member.identity })
check(woken.background == nil and woken.initialize(fakeActor, {}) == true and #applied == 1,
    "a restored member keeps its saved background and skills")
persistence.initializeRestoredActor, persistence.applySkills = restore, applySkills

-- Waiting, and names that are not the add-on's own Folk.
expect("ghost", "waiting", { met = false, stage = "unmet" })
unreadable("sleeping_it_off")
unreadable("nobody")
unreadable(prefix .. "ghost")

local made = {}
local function place(name)
    local actorId = "sc-q6a-" .. name
    local record = actorFor(actorId)
    local group, reason = Factions.createOddballGroup({
        kind = "resident", room = "garage", spawn = point,
        house = { id = "fixture-q6a-" .. name, anchor = point, interior = { point },
            openings = {}, bounds = { x1 = 100, y1 = 100, x2 = 104, y2 = 104, z = 0 } },
    }, assert(Oddballs.definition(prefix .. name)))
    check(group ~= nil, name .. ": " .. tostring(reason))
    expect(name, "waiting", { met = false })
    group.members[1].actorId = actorId
    group.standing = "Wary"
    record.factionId = group.id
    check(Oddballs.spawned(group, nil) == true, name .. " appears")
    made[name] = group.id
    return group, actorId
end

local function join(group, actorId, stage)
    -- In the game the player has always met them by then (within 6 m, in sight).
    check(Oddballs.markMet(group, "direct"), "meet " .. actorId)
    check(Recruitment.ask(group, player, false), "ask " .. actorId)
    check(Recruitment.startTrial(group, player, false), "trial " .. actorId)
    expect(string.sub(group.oddball.id, #prefix + 1), "active", { person = actorId, met = true })
    group.oddball.stage = stage or group.oddball.stage
    check(Recruitment.decide(group, player, "join"), "join " .. actorId)
    check(Commands.peek(records[actorId].actor).folk == group.oddball.id,
        "the companion carries its Folk ID into departures")
end

-- Active, met, and the add-on's own stage.
local wanderer = place("wanderer")
expect("wanderer", "active", { person = "sc-q6a-wanderer", met = false, stage = "unmet" })
check(Oddballs.markMet(wanderer, "direct"), "the player meets the wanderer")
wanderer.oddball.stage = "asked_for_water"
expect("wanderer", "active", { person = "sc-q6a-wanderer", met = true, stage = "asked_for_water" })

-- Joined companions: one stays, one is dismissed, one dies, one is cleaned
-- up dead; the stage stays the add-on's.
local loyal, loyalId = place("loyal")
join(loyal, loyalId, "settled_in")
expect("loyal", "recruited", { companion = loyalId, stage = "settled_in", met = true })
local keeper, keeperId = place("keeper")
join(keeper, keeperId, "trusted")
expect("keeper", "recruited", { companion = keeperId, stage = "trusted" })
SC.Lifecycle.publishDeparture(keeperId, "dismissed", nil, prefix .. "keeper")
expect("keeper", "left", { companion = keeperId, stage = "trusted" })
SC.Lifecycle.publishDeparture(keeperId, "retired", nil, prefix .. "keeper")
-- A later departure never rewrites an ending.
expect("keeper", "left", { companion = keeperId })
local mourned, mournedId = place("mourned")
join(mourned, mournedId)
check(Factions.memberDied({ id = mournedId }), "the joined companion's death reaches its Folk group")
expect("mourned", "dead", { companion = mournedId })
SC.Lifecycle.publishDeparture(mournedId, "dismissed", nil, prefix .. "mourned")
expect("mourned", "dead", { companion = mournedId })
local faded, fadedId = place("faded")
join(faded, fadedId)
SC.Lifecycle.publishDeparture(fadedId, "retired", nil, prefix .. "faded")
expect("faded", "dead", { companion = fadedId })
local absent, absentId = place("absent")
join(absent, absentId)

-- Dead before joining.
local fallen, fallenId = place("fallen")
check(Oddballs.markMet(fallen, "direct"), "the player meets the fallen Folk")
check(Factions.memberDied({ id = fallenId, factionId = fallen.id }), "the stranger's death reaches the group")
expect("fallen", "dead", { met = true })

-- Departures of other companions never touch a Folk ending.
SC.Lifecycle.publishDeparture(loyalId, "dismissed", nil, "sleeping_it_off")
SC.Lifecycle.publishDeparture(loyalId, "dismissed", nil, nil)
expect("loyal", "recruited", { companion = loyalId })

-- The answer is a copy.
local copy = fixture.handle.folk.get("loyal")
copy.state, copy.companion, copy.stage = "dead", "sc-other", "edited"
expect("loyal", "recruited", { companion = loyalId, stage = "settled_in" })
check(loyal.oddball.stage == "settled_in", "editing the answer leaves the story alone")

ModData.add(checkpoint, made)
save()
SC_ADDON_HARNESS_REPORT = "API_FOLK_STATUS_PASS checks=" .. checks
