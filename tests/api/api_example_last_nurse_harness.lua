-- SPDX-License-Identifier: MIT
local SC, F = LivingFellows, SCExampleTest
local API, Host = SC.API, SC.ApiHost
local SARAH, OTHER = "sc-example", "sc-other"
local sarah, other = F.person(SARAH, false), F.person(OTHER, true)
local label = "Speak with Sarah"

local author = {
    key = "sarah", name = "Sarah Miller", gender = "female", background = "nurse",
    skills = { Doctor = 5 },
    dialogue = { text = "A question.", choices = {
        { label = "Yes.", reply = "Come along.", unlockRecruitment = true },
        { label = "No.", reply = "Stay safe." },
    } },
}
local function same(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return a == b end
    for key, value in pairs(a) do if not same(value, b[key]) then return false end end
    for key in pairs(b) do if a[key] == nil then return false end end
    return true
end
local original = assert(Host.copyData(author, { entries = 64, depth = 6 }))
local helper = assert(LastNurseStory { id = "test.nurse-table", name = "Table fixture", version = "1" })
assert(helper.defineSurvivor(author) and same(author, original), "helper leaves the author's nested table alone")
local ok, reason = helper.defineSurvivor(author)
assert(ok == false and reason == "already_defined", "only one survivor per helper")

-- A real duplicate menu name is refused after the recruitment gate and
-- conversation register. Restore a saved promise to challenge the gate.
local registerAddon = API.addon
API.addon = function(info)
    local lf = assert(registerAddon(info))
    assert(lf.interactions.define { name = "sarah", label = "Reserved fixture row",
        available = function() return false end, run = function() error("reserved row ran") end })
    return lf
end
local partial = assert(LastNurseStory { id = "test.nurse-partial", name = "Partial fixture", version = "1" })
API.addon = registerAddon
ok, reason = partial.defineSurvivor(author)
assert(ok == false and reason == "interaction_taken" and same(author, original), "partway registration refused")
local records = {}
F.boot()
for _, record in ipairs(Host.ordered()) do records[record.id] = record end
assert(SC.AddonDialogue.has("test.nurse-partial", "sarah") and not (records["test.nurse-partial"].eventListeners and
        records["test.nurse-partial"].eventListeners["game.ready"]),
    "partial registration bound its dialogue but must not use game.ready")
F.restore(nil)
local partialSave = F.save()
partialSave.addons["test.nurse-partial"].data.promised = true
F.restore(partialSave)
F.partialId = SARAH
local closed = assert(F.recruitment({ id = SARAH, source = "test.nurse-partial", key = "sarah" }))
assert(not closed(SARAH), "partial registration with a saved promise must stay closed")
F.partialId = nil
F.noPlayer = true
F.ready()
assert(#F.requests == 0, "no spawn without the local player")
F.noPlayer = false
F.ready()
assert(#F.requests == 1 and not F.requests[1].canRecruit(SARAH), "only the shipped story asks for a stranger")
local first = F.save()
F.restore(nil)
F.restore(first)
F.ready()
assert(#F.requests == 1, "pending request survives reload")
F.status, F.statusReason = "failed", "spawn_not_found"
F.ready()
assert(#F.requests == 1, "an unknown request must not be replayed")
F.statusReason = "api_unavailable"
F.ready()
assert(#F.requests == 1, "API unavailability is not a confirmed spawn failure")
F.statusReason = "square_unsafe"
F.ready()
assert(#F.requests == 2, "a confirmed spawn failure gets another try")
F.status, F.statusReason = nil, nil

F.id = SARAH
F.ready()
assert(#F.requests == 2, "a present Sarah is never requested again")
local guard = assert(F.recruitment({ id = SARAH, source = F.owner, key = "sarah" }))
local row = assert(F.menu(sarah, label))
assert(not F.menu(other, label) and not guard(SARAH), "only Sarah has the offer, with recruitment closed")
local interaction = assert(records[F.owner].interactionDefinitions[1])
interaction.run(OTHER)
assert(not SC.AddonDialogue.current(), "an unrelated person cannot run Sarah's conversation")
sarah.recruited = true
assert(not F.menu(sarah, label), "offer requires a stranger")
sarah.recruited = false
F.missingSnapshot = true
assert(not F.menu(sarah, label), "offer needs a current snapshot")
F.missingSnapshot = false

row()
assert(SC.AddonDialogue.current().id == SARAH and F.pick("I can't make that promise."),
    "Sarah's refusal branch")
assert(SC.AddonDialogue.current().text[1] == "I understand. Come back if you change your mind.")
assert(F.pick("Goodbye.") and not SC.AddonDialogue.current() and not guard(SARAH) and F.menu(sarah, label),
    "refusal closes the window and leaves recruitment closed and the offer open")
row()
assert(F.pick("I promise.") and SC.AddonDialogue.current().text[1] ==
    "Then I'm coming with you. Ask me along when you're ready.", "Sarah's promise branch")
assert(F.pick("Goodbye.") and not SC.AddonDialogue.current())
assert(guard(SARAH) and F.requests[2].canRecruit(SARAH) and not F.menu(sarah, label),
    "promise opens recruitment and removes the offer")
row()
assert(not SC.AddonDialogue.current(), "a stale right-click row cannot reopen the offer")
local promised = F.save()
F.restore(nil)
assert(not guard(SARAH), "clear the in-memory promise")
F.restore(promised)
F.ready()
assert(guard(SARAH) and not F.menu(sarah, label) and #F.requests == 2, "the promise survives reload")

F.id = nil
-- A confirmed failure would be retried were it not for the terminal fate.
F.status, F.statusReason = "failed", "square_unsafe"
for _, fate in ipairs({ "left", "died" }) do
    F.restore(promised)
    F.fate = fate
    F.ready()
    assert(#F.requests == 2, "no return after " .. fate)
end
assert(same(author, original), "callbacks never change the author's table")
SC_TEST_REPORT = "API_EXAMPLE_LAST_NURSE_PASS"
