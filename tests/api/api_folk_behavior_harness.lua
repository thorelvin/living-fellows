-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local U, O, F, fixture = SC.GameplayUtil, SC.Oddballs, SC.Factions, FolkBehaviorFixture
local prefix = "fixture.folk-behavior:"
local tile = { x = 100, y = 100, z = 0 }
fixture.locale = "PTBR"
local room = { getName = function() return "garage" end }
function tile:getRoom() return room end
local point = { x = tile.x, y = tile.y, z = tile.z }
local actor = { x = tile.x, y = tile.y, z = tile.z, square = tile, id = "sc-u2-folk-actor" }
local data = { SC_Id = actor.id }
function actor:getModData() return data end
local player = { x = 101, y = 100, z = 0, square = tile }
local record = { id = actor.id, actor = actor, recruited = false }
local age = 3 * 24 + 6
function getGameTime()
    return { getWorldAgeHours = function() return age end, getTimeOfDay = function() return 13.5 end }
end
local visible, speechAccepted, spoken = true, true, {}
U.canSee = function() return visible end
U.gridSquare = function() return tile end
U.isClearActorSpawnSquare = function(square) return square == tile end
U.say = function(speaker, line)
    assert(speaker == actor)
    if not speechAccepted then return false end
    spoken[#spoken + 1] = line
    return true
end
local byId, idOf, isActive = SC.Registry.byId, SC.Registry.idOf, SC.Registry.isActive
SC.Registry.byId = function(id) return id == actor.id and record or byId(id) end
SC.Registry.idOf = function(value) return value == actor and actor.id or idOf(value) end
SC.Registry.isActive = function(value, id)
    if value == actor or id == actor.id then return value == record.actor and id == record.id end
    return isActive(value, id)
end
-- The mock actor bypasses spawning. Restore the real faction membership index
-- so the recruitment guard can verify the same member before and after the call.
local function linkMember(group)
    local member = group.members[1]
    member.actorId, record.factionId = actor.id, group.id
    assert(F.restoreMemberFromRecruitment(group.id, member.key, actor.id, "fixture"))
    assert(F.affiliation(record).member == member)
end
SC.Config._setForTests("factionRecruitmentEnabled", true)

local template = assert(O.definition(prefix .. "post"))
assert(template.firstEligibleWorldDay == 5 and template.rooms.garage
    and template.kit.items[1] == "Base.Hammer" and template.roomGuard == false)
assert(O.definition(prefix .. "pace").roomContains[1] == "workshop")
local group = assert(F.createOddballGroup({
    kind = "resident", room = "garage", spawn = point,
    house = { id = "folk-behavior-fixture-house", anchor = point, interior = { point },
        openings = {}, bounds = { x1 = 100, y1 = 100, x2 = 102, y2 = 102, z = 0 } },
}, template))
assert(not O.canRecruit(group) and fixture.recruit == 0, "an absent member reached canRecruit")
linkMember(group)
group.standing = "Wary"
record.identity = group.members[1].identity
assert(record.identity.forename == "Fellow" and record.identity.nameText.forename.translate == "UI_FolkFixture_Mae")
assert(F.displayName(group) == "Maia Fixture" and SC.Names.displayName(record, false) == "Maia Fixture",
    "Folk name did not resolve in the active language")
local englishReads = 0
local english = SCBridge.addonEnglishText
SCBridge.addonEnglishText = function(key)
    englishReads = englishReads + 1
    return english(key)
end
assert(SC.FolkIdentity.nameParts(record.identity, "PTBR") == "Maia" and englishReads == 1)
assert(SC.FolkIdentity.nameParts(record.identity, "PTBR") == "Maia" and englishReads == 1,
    "every rendering frame repeated the same Folk catalog lookup")
fixture.locale = "EN"
assert(SC.FolkIdentity.nameParts(record.identity, "EN") == "Mae" and englishReads == 2,
    "the rendering cache ignored the language change")
SCBridge.addonEnglishText = english
assert(F.displayName(group) == "Mae Fixture" and SC.Names.displayName(record, false) == "Mae Fixture",
    "showing the same actor after a language change reused a name")
fixture.locale = "PTBR"
assert(group.oddball.stage == "unmet" and not O.canRecruit(group)
    and group.oddball.stage == "unmet" and fixture.recruit == 1,
    "the first recruitment check must see the exact unmet person once")

-- An unseen visitor does not greet. The eventual greeting uses real Dialogue
-- and does not advance its receipt twice.
visible = false
assert(O.pulseGroup(group, player, 5000) and not group.discovered and #spoken == 0)
visible = true
assert(O.pulseGroup(group, player, 5500) and group.discovered and spoken[1] == "Mind the step.")
assert(O.pulseGroup(group, player, 9000) and #spoken == 1 and group.oddball.greeted)

local function option(id)
    for _, row in ipairs(O.menuOptions(group, player, actor)) do
        if row.id == id then return row end
    end
end
assert(option("ask").enabled and option(":recruitment_ask") == nil)
assert(option("ask").label == "Fale com a Maia", "Folk menu ignored the active language")
fixture.locale = "EN"
assert(option("ask").label == "Ask Mae", "Folk menu cached its label across a language change")
fixture.locale = "PTBR"
local testedEnabled = fixture.enabled
player.z = 1
assert(O.storyAction(group.id, "ask", player) == false and fixture.enabled == testedEnabled)
player.z = 0
local function outOfReach()
    local accepted, reason, _, feedback = O.storyAction(group.id, "ask", player)
    return accepted == false and reason == "folk_unreachable" and feedback == "folk_out_of_reach"
        and fixture.enabled == testedEnabled
end
visible = false
assert(outOfReach(), "a choice behind a wall reads as too far away")
visible = true
player.x = 115
assert(outOfReach(), "a choice from across the yard reads as too far away")
player.x = 101
fixture.allowed = false
assert(O.storyAction(group.id, "ask", player) == false and fixture.choose == 0)
fixture.allowed = true
for _, mode in ipairs({ "decline", "invalid", "throw" }) do
    fixture.mode = mode
    assert(O.storyAction(group.id, "ask", player) == false
        and group.oddball.stage == "unmet" and #spoken == 1, mode .. " committed a choice")
end
fixture.mode = nil
speechAccepted = false
assert(O.storyAction(group.id, "ask", player) == false and group.oddball.stage == "unmet"
    and group.oddball.lines.answer == nil and #spoken == 1, "refused speech advanced the story")
speechAccepted = true
assert(O.storyAction(group.id, "ask", player) == true and group.oddball.stage == "traded"
    and spoken[2] == "Posso, sim.", "Folk answer ignored the active language")
assert(O.storyAction(group.id, "ask", player) == true and spoken[3] == "See how the day goes.")
fixture.locale = "EN"
assert(O.storyAction(group.id, "ask", player) == true and spoken[4] == "I reckon I can.",
    "Folk line cached its translation across a language change")
fixture.mode = "spoken_decline"
local dialogueAccepted, dialogueReason, dialogueSpoken = O.storyAction(group.id, "ask", player)
assert(dialogueAccepted == true and dialogueReason == nil and dialogueSpoken == true
    and spoken[5] == "See how the day goes." and group.oddball.stage == "traded",
    "a choice that replies with speech alone keeps its stage and reports the spoken reply")
fixture.mode = nil
fixture.locale = "PTBR"
assert(option(":recruitment_ask").enabled, "approved recruitment missing from Talk choices")
assert(O.storyAction(group.id, ":recruitment_ask", player) == true
    and group.recruitment.status == "candidate", "Talk did not invoke ordinary recruitment")
assert(option(":recruitment_trial").enabled)

local began, trialReason = O.storyAction(group.id, ":recruitment_trial", player)
assert(began == true and group.recruitment.status == "trial", tostring(trialReason))
local state = SC.Commands.peek(actor)
assert(state.factionId == nil and state.recruited == true and state.folk == prefix .. "post"
    and SC.FolkIdentity.recruitedVoice(state) == nil and data.SC_FolkFacts == nil,
    "the real trial applied the permanent speech preference")
assert(group.recruitment.origin.folkFacts.voice == "caring", "trial receipt lost the verified preference")
assert(#O.menuOptions(group, player, actor) == 0 and not O.canRecruit(group))
age = age + 24
local joined, joinReason = SC.FactionRecruitment.decide(group, player, "join")
assert(joined == true and group.recruitment.status == "joined"
    and group.members[1].departedActorId == actor.id, tostring(joinReason))
state = SC.Commands.peek(actor)
assert(SC.FolkIdentity.recruitedVoice(state) == "caring" and data.SC_FolkFacts.voice == "caring"
    and record.state.folkFacts.voice == "caring", "ordinary join did not persist the preference")
assert(#O.menuOptions(group, player, actor) == 0 and O.groupForActor(actor) == nil)

local source = { brave = { "Brave voice." }, caring = { "Caring voice." } }
assert(SC.Dialogue.choose(actor, "fixture.after_join", source, nil, { state = state }) == "Caring voice.",
    "ordinary Dialogue ignored the recruited voice preference")
local definition = O.definition
O.definition = function(id) if id ~= prefix .. "post" then return definition(id) end end
local persisted = SC.FolkIdentity.savedFacts(state.folk, state.folkFacts)
assert(persisted and persisted.voice == "caring" and SC.FolkIdentity.recruitedVoice(state) == "caring",
    "removing the add-on altered the saved companion speech preference")
O.definition = definition

-- Use the production capture boundary with a localized native descriptor
-- string to prove the save uses the stable key and native fallback only.
function actor:getDescriptor()
    return {
        getForename = function() return "Maia" end,
        getSurname = function() return "Fixture" end,
        isFemale = function() return true end,
    }
end
local captureIdentity = SC.Persistence._captureIdentityForTests
local savedIdentity = captureIdentity(record, actor)
local reference = record.identity.nameText.forename
assert(savedIdentity.forename == "Fellow" and savedIdentity.surname == "Fixture"
    and savedIdentity.nameText.forename.translate == reference.translate
    and savedIdentity.nameText.forename ~= reference,
    "companion capture did not preserve a detached name key")
local priorIdentity = captureIdentity({ identity = { forename = "Past", surname = "Save" } }, {})
assert(priorIdentity.forename == "Past" and priorIdentity.surname == "Save" and priorIdentity.nameText == nil,
    "ordinary pre-P3 identity changed")
local reloaded = { identity = savedIdentity }
fixture.locale = "EN"
assert(SC.Names.displayName(reloaded, false) == "Mae Fixture", "saved key reused a previous locale")
fixture.uninstalled = true
assert(SC.Names.displayName(reloaded, false) == "Fellow Fixture"
    and savedIdentity.nameText.forename.translate == reference.translate, "removed add-on lost the saved key")
assert(SC.Names.displayName({ identity = priorIdentity }, false) == "Past Save",
    "plain saved names are not interchangeable with translated keys")
fixture.locale, fixture.uninstalled = "PTBR", nil

-- A second exact actor starts a trial, then the encounter goes missing.
actor = { x = tile.x, y = tile.y, z = tile.z, square = tile, id = "sc-u2-folk-orphan" }
data = { SC_Id = actor.id }
function actor:getModData() return data end
record = { id = actor.id, actor = actor, recruited = false }
local orphan = assert(F.createOddballGroup({
    kind = "resident", room = "workshop", spawn = point,
    house = { id = "folk-behavior-orphan-house", anchor = point, interior = { point },
        openings = {}, bounds = { x1 = 100, y1 = 100, x2 = 102, y2 = 102, z = 0 } },
}, O.definition(prefix .. "pace")))
linkMember(orphan)
assert(O.storyAction(orphan.id, ":recruitment_ask", player) == true)
assert(O.storyAction(orphan.id, ":recruitment_trial", player) == true and data.SC_FolkFacts == nil)
local missing = O.isMissingAddon
O.isMissingAddon = function(group) return group == orphan or missing(group) end
O.definition = function(id) if id ~= prefix .. "pace" then return definition(id) end end
assert(O.pulseMissingAddon(orphan, player, 10000) == true and orphan.recruitment.status == "joined")
assert(data.SC_FolkFacts and data.SC_FolkFacts.voice == "cautious"
    and SC.FolkIdentity.recruitedVoice(SC.Commands.peek(actor)) == "cautious",
    "the absent add-on lost the durable trial speech preference")
O.isMissingAddon, O.definition = missing, definition

for _, row in ipairs({
    { "post", true, "at_folk_post" }, { "pace", true, "folk_pace_paused" },
    { "landmark", false, "folk_landmark_paused" }, { "roadside", false, "waiting_roadside" },
}) do
    room = row[2] and { getName = function() return "fixture" end } or nil
    local movementGroup = {
        id = "fixture-" .. row[1], standing = "Wary", lifecycle = "active",
        oddball = { id = prefix .. row[1], stage = "unmet", site = { spawn = point } },
    }
    local intent = assert(O.intentFor(actor, player, { threatCount = 0 }, movementGroup))
    assert(intent.mode == "folk_" .. row[1], "registered template lost its stock " .. row[1] .. " intent")
    local handled, reason = O.update(actor, player, {}, intent, movementGroup)
    assert(handled == true and reason == row[3],
        "registered template did not dispatch stock " .. row[1] .. " movement: " .. tostring(reason))
end

local factionSave = assert(F.export())
assert(factionSave.groups[group.id].name == "Fellow Fixture"
    and factionSave.groups[group.id].members[1].identity.nameText.forename.translate == reference.translate,
    "faction export captured localized text instead of the key")
fixture.locale = "EN"
assert(F.restore(factionSave))
assert(F.displayName(assert(F.group(group.id))) == "Mae Fixture",
    "faction restore lost the key or reused a previous locale")

SC_ADDON_HARNESS_REPORT = "API_FOLK_BEHAVIOR_PASS movement=4 greeting=once clicks=live recruitment=stock voice=saved name_key=restored folk_locale=late"
