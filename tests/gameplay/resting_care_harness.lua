-- SPDX-License-Identifier: MIT
-- Real Medical assessment, supply choice, ownership and start. Only the stock
-- first aid queue and the seated post are stood in for.
local SC, F = LivingFellows, LivingFellows.TestMedicalProcedures
local M, U = SC.Medical, SC.GameplayUtil
local checks = 0
local function check(value, label)
    checks = checks + 1
    assert(value, "resting care " .. checks .. ": " .. label)
end

local starts, moves, status, wounded = {}, {}, "active", nil
local priorActions = SC.NativeActions
SC.NativeActions = { visualStatus = function() return "none" end, clearVisual = function() end,
    cancelVisual = function() return true end, noteResult = function() end }
local saved = { native = SC.NativeMedicalActions, move = U.move, byId = SC.Registry.byId,
    full = SC.Rescue and SC.Rescue.fullRecruit, rest = SC.Commands.patientAtRest, now = U.nowMs }
local clock = U.nowMs()
U.nowMs = function() return clock end
SC.Rescue = SC.Rescue or {}
SC.NativeMedicalActions = {
    startFirstAid = function(helper, patient, part, kind, item, options)
        assert(options.valid() == true, "the start was not permitted")
        starts[#starts + 1] = { helper = helper, patient = patient, part = part, kind = kind, item = item, commit = options.commit }
        return true, "first_aid_started", starts[#starts]
    end,
    firstAidStatus = function() return status, nil, { achieved = status == "completed" } end,
    cancelFirstAid = function() return true, "cancelled", {} end,
}
U.move = function(_, _, intent) moves[#moves + 1] = intent.action return true end
local recruit, seated = true, true
SC.Rescue.fullRecruit = function() return recruit end
SC.Commands.patientAtRest = function() return seated end

local function patient(parts, items)
    local actor = F.actor(parts, items)
    SC.Registry.byId = function() return { actor = actor, rescueLeg = "right", recruited = true } end
    starts, moves, status, recruit, seated = {}, {}, "active", true, true
    return actor
end
local function care(actor)
    clock = clock + 2100
    M.invalidate(actor)
    local runtime = U.actorState(actor)
    return M.restingCare(actor, runtime, M.assess(actor), runtime.snapshot)
end
local function untouched(actor, reason, label)
    local okay, why = care(actor)
    check(not okay and #starts == 0 and #moves == 0 and M.peek(actor) == nil, label)
    check(why == reason, label .. " reason " .. tostring(why))
end
local function bleeding() return F.part({ isBleeding = true, scratchTime = 6 }) end

do
    local bandage = F.item("Base.Bandage")
    wounded = bleeding()
    local actor = patient({ wounded }, { bandage })
    local begun, why = care(actor)
    check(begun == true and #starts == 1, "a carried bandage starts the stock action once " .. tostring(why))
    local first = starts[1]
    check(first.helper == actor and first.patient == actor and first.kind == "bandage"
        and first.item == bandage and first.part == wounded, "the patient treats their own bleeding wound")
    check(#moves == 0, "nothing makes the patient walk, kneel or stand")
    check(care(actor) == true and #starts == 1, "the running bandage is polled, not restarted")
    M.invalidate(actor)
    check(first.commit(function()
        wounded:setBandaged(true, 10, false, "Base.Bandage")
        wounded.isBleeding = false
        actor.inventory:Remove(bandage)
        return true, "bandaged"
    end) == true, "the stock action may apply the bandage")
    status = "completed"
    local closed, result = care(actor)
    check(closed == true and M.peek(actor) == nil, "a verified bandage closes the treatment " .. tostring(result))
    starts = {}
    untouched(actor, "not_bleeding", "a closed wound needs no more care")
end
do
    -- Nothing carried: clothes could be torn by a standing companion.
    local shirt = F.item("Base.Tshirt_White", { bodyLocation = "Tshirt", fabricType = "Cotton" })
    function shirt:getFabricType() return "Cotton" end
    untouched(patient({ bleeding() }, { shirt }), "no_bandage", "without a bandage the patient waits for help")
    untouched(patient({ bleeding() }, {}), "no_bandage", "an empty pocket means waiting for help")
end
do
    -- The wife in the first story: a broken leg, no bleeding, and a splint in reach.
    local leg = F.part({ fractureTime = 40 })
    function leg:getFractureTime() return 40 end
    untouched(patient({ leg }, { F.item("Base.Splint"), F.item("Base.Bandage") }), "not_bleeding",
        "a broken leg is never splinted by the patient")
    untouched(patient({ F.part({ scratchTime = 6 }) }, { F.item("Base.Bandage") }), "not_bleeding",
        "a wound that does not bleed waits")
end
do
    local actor = patient({ bleeding() }, { F.item("Base.Bandage") })
    recruit = false
    untouched(actor, "patient_not_resting", "someone who has not joined keeps their own story")
    recruit, seated = true, false
    untouched(actor, "patient_not_resting", "a patient being lifted or moved is left alone")
    seated = true
    U.actorState(actor).snapshot.immediateCount = 1
    untouched(actor, "unsafe_self_care", "danger comes first")
    U.actorState(actor).snapshot.immediateCount = 0
    local helper = F.actor({ F.part({}) }, {})
    helper.square = actor.square
    check(M.claimPatient(helper, actor, clock), "a helper holds the patient")
    clock = clock - 2000
    untouched(actor, "patient_already_treated", "a helper already at work keeps the patient")
    M.releasePatient(helper)
    check(care(actor) == true and #starts == 1, "care starts once the helper lets go")
    M.cancel(actor, "fixture_complete")
end

SC.NativeMedicalActions, U.move, SC.Registry.byId, U.nowMs = saved.native, saved.move, saved.byId, saved.now
SC.Rescue.fullRecruit, SC.Commands.patientAtRest = saved.full, saved.rest
SC.NativeActions = priorActions
SC_TEST_REPORT = "RESTING_CARE checks=" .. checks
