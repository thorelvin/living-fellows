-- SPDX-License-Identifier: MIT
-- Production care selection with every clinical rule replaced by a switch, so
-- only the ordering between wounds, medicine and herbal poultices is tested.
local SC = LivingFellows
local Medical, P, M = SC.Medical, SC.MedicalProcedures, SC.MedicalMedicines
local checks = 0
local function check(value, why)
    checks = checks + 1
    assert(value, "poultice priority " .. checks .. ": " .. why)
end

local patient, medic = { name = "patient" }, { name = "medic" }
local wound, medicine, poultice, missing, carried
P.refreshInfectionEpisodes = function() end
P.need = function() return wound end
M.need = function() return medicine end
P.poulticeNeed = function(who, _, context, untreated)
    assert(who == patient and context.helper == medic, "poultice need reads the patient and the medic")
    if poultice and untreated == wound then return poultice end
end
P.prepare = function(helper, need)
    assert(helper == medic and need == wound, "dressing supplies are checked for the exact wound")
    return nil, missing
end
M.carriedDoses = function(actor, kind)
    assert(actor == medic, "pills in hand are the medic's own")
    return carried[kind] or 0
end
local function pick()
    return Medical.selectCareNeed(patient, { wounds = {} }, { helper = medic })
end
local function reset()
    wound, medicine, missing, carried = nil, nil, nil, {}
    poultice = { kind = "apply_plantain", helper = medic, rank = 10.5 }
end

reset()
check(pick() == poultice, "a waiting poultice is applied when nothing else is needed")
local painkillers = { kind = "take_painkillers", rank = 11, wholeBody = true }
medicine = painkillers
check(pick() == poultice, "the poultice goes first while painkillers still have to be fetched")
carried.take_painkillers = 2
check(pick() == painkillers, "painkillers already in hand go before a poultice")
local antibiotics = { kind = "take_antibiotics", rank = 12, wholeBody = true }
medicine, carried = antibiotics, {}
check(pick() == poultice, "the poultice goes first while antibiotics still have to be fetched")
carried.take_antibiotics = 1
check(pick() == antibiotics, "antibiotics already in hand go before a poultice")
medicine, carried = { kind = "take_painkillers", pending = true, wholeBody = true }, {}
check(pick() == medicine, "a medicine dose already under way finishes first")

reset()
wound = { kind = "bandage", rank = 1 }
check(pick() == wound, "fresh bleeding always comes first")
wound = { kind = "bandage", rank = 7 }
check(pick() == wound, "an open wound is dressed before any poultice")
wound = { kind = "disinfect_wound", rank = 6 }
check(pick() == wound, "a wound is disinfected when the disinfectant is at hand")
poultice.kind = "apply_garlic"
missing = "no_disinfectant"
check(pick() == poultice, "wild garlic covers an infected wound when there is no disinfectant")
missing = "medical_needs_active"
check(pick() == wound, "only a missing supply hands the wound to a poultice")
missing, poultice.kind = "no_stitching_kit", "apply_plantain"
wound = { kind = "stitch_wound", rank = 5 }
check(pick() == poultice, "plantain covers a deep wound when there is no stitching kit")
wound, missing, poultice.kind = { kind = "disinfect_wound", rank = 6 }, "no_disinfectant", "apply_garlic"
medicine, carried = antibiotics, { take_antibiotics = 1 }
check(pick() == antibiotics, "carried antibiotics beat garlic for an infection without disinfectant")
SC_TEST_REPORT = "MEDICAL_POULTICE_PRIORITY_PASS checks=" .. checks
print(SC_TEST_REPORT)
