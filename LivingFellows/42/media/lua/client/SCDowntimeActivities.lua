-- SPDX-License-Identifier: MIT
-- Downtime activity definitions. Owners are LivingFellows module names.
LivingFellows = LivingFellows or {}

local Activities = {}
LivingFellows.DowntimeActivities = Activities

Activities.contract = {
    id = "Stable runtime activity kind.",
    family = "Related downtime activities.",
    module = "Feature owner on LivingFellows, or false for the shared controller.",
    visual = "Uses the shared supervised visual action.",
    restPosture = "Counts as a resting posture.",
    sleepInterruptible = "Can yield to a bed when the companion needs sleep.",
    seatedTask = "Can use the shared sit-first task selection.",
    coolingKey = "Key checked by ambient cooling, or false.",
    coolingMs = "Ambient cooldown in milliseconds, or false.",
    probe = "Named cadence check for ambient selection, or false.",
    candidate = "Ordered provider or shared candidate selection policy, or false.",
}

local radioProbe = { key = "downtime_radio_listen_probe", intervalMs = 12000 }

local function candidate(policy)
    return {
        order = policy.order or false, factory = policy.factory or false,
        gate = policy.gate or false, early = policy.early or false,
        alternatives = policy.alternatives or false, ambientOnly = policy.ambientOnly or false,
        items = policy.items or false, inventoryCooldown = policy.inventoryCooldown or false,
        cool = policy.cool or false, hint = policy.hint or false, pending = policy.pending or false,
        setupCooling = policy.setupCooling or false, seat = policy.seat or false,
        repeatCooldown = policy.repeatCooldown or false, followCooldown = policy.followCooldown or false,
    }
end

local builtins = {
    { id = "sit", family = "rest", module = false,
        visual = false, restPosture = true, sleepInterruptible = true, seatedTask = false,
        coolingKey = false, coolingMs = false, probe = false,
        candidate = candidate { seat = "chair", repeatCooldown = true, followCooldown = true },
        prepare = false, prepareOnly = false, timing = "timeSit", begin = "startFurniture",
        complete = "accepted", completeFailure = "sit_verification_failed",
        completionEffects = { keepSeat = "keepChairSeat",
            seatPendingField = { tv_watch = "tvSeatPendingUntil", radio_listen = "radioSeatPendingUntil" } },
        approach = "approachSit", pollEarly = false, pollBeforeNative = false,
        poll = false, settleNativeCare = false, waitComplete = "waitChairRest", fail = "coolSeat",
        releaseEffects = { route = "retireFurniture" }, hold = { yieldForDelivery = true, claimCamp = "claimChairCamp", conversation = "chairReply" },
        posture = "furniture", durationKey = false,
        parkingDeparture = true, floorRecovery = false, fieldBreak = false, waitOnRequest = false, showerInterior = false,
        washDressing = false, mending = false, protectsCheckIn = false, sharedDevice = false, passengerPose = false,
        nativeCareModule = false, diaryObservation = false },
    { id = "rest_bed", family = "rest", module = false,
        visual = false, restPosture = true, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, coolingMs = false, probe = false,
        candidate = candidate { seat = "bed", early = "bed" },
        prepare = false, prepareOnly = false, timing = "timeBed", begin = "startFurniture",
        complete = "accepted", completeFailure = "bed_rest_verification_failed",
        completionEffects = { keepSeat = "keepRestSeat", beforeFactTime = "recordWake" },
        approach = "approachBed", pollEarly = false, pollBeforeNative = false,
        poll = false, settleNativeCare = false, waitComplete = "waitBedRest", fail = "coolSeat",
        releaseEffects = { route = "retireFurniture", beforeReservations = "releaseBed" }, hold = { keepCampLease = true },
        posture = "bed", durationKey = false,
        parkingDeparture = false, floorRecovery = false, fieldBreak = false, waitOnRequest = false, showerInterior = false,
        washDressing = false, mending = false, protectsCheckIn = true, sharedDevice = false, passengerPose = false,
        nativeCareModule = false, diaryObservation = false },
    { id = "rest_floor", family = "rest", module = false,
        visual = false, restPosture = true, sleepInterruptible = true, seatedTask = false,
        coolingKey = false, coolingMs = false, probe = false,
        candidate = candidate { seat = "floor" },
        prepare = false, prepareOnly = false, timing = "timeFloor", begin = "startFloor",
        complete = "accepted", completeFailure = "floor_rest_verification_failed",
        completionEffects = { beforeFollowExit = "seatForTask", keepSeat = "keepRestSeat" },
        approach = "approachFloor", pollEarly = false, pollBeforeNative = false,
        poll = false, settleNativeCare = false, waitComplete = "waitFloorRest", fail = false,
        releaseEffects = false, hold = false,
        posture = "ground", durationKey = false,
        parkingDeparture = false, floorRecovery = true, fieldBreak = false, waitOnRequest = false, showerInterior = false,
        washDressing = false, mending = false, protectsCheckIn = false, sharedDevice = false, passengerPose = false,
        nativeCareModule = false, diaryObservation = false },

    { id = "wash_self", family = "washing", module = "NativeCareActions",
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, coolingMs = false, probe = false,
        candidate = candidate { order = 4, factory = "wash", items = true,
            alternatives = { "wash_equipment", "wash_bandage" } },
        prepare = "prepareCare", prepareOnly = false, timing = false, begin = "startWash",
        complete = "nativeCare", completeFailure = "wash_self_commit_failed",
        completionEffects = false,
        approach = "approachWash", pollEarly = false, pollBeforeNative = false,
        poll = false, settleNativeCare = false, waitComplete = false, fail = false,
        releaseEffects = false, hold = false,
        posture = false, durationKey = false,
        parkingDeparture = false, floorRecovery = false, fieldBreak = false, waitOnRequest = false, showerInterior = false,
        washDressing = false, mending = false, protectsCheckIn = true, sharedDevice = false, passengerPose = false,
        nativeCareModule = false, diaryObservation = { scene = "washed", importance = 12, observe = false } },
    { id = "wash_equipment", family = "washing", module = "NativeCareActions",
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, coolingMs = false, probe = false, candidate = false,
        prepare = "prepareCare", prepareOnly = false, timing = false, begin = "startWash",
        complete = "nativeCare", completeFailure = "wash_equipment_commit_failed",
        completionEffects = false,
        approach = "approachWash", pollEarly = false, pollBeforeNative = false,
        poll = false, settleNativeCare = false, waitComplete = false, fail = false,
        releaseEffects = false, hold = false,
        posture = false, durationKey = false,
        parkingDeparture = false, floorRecovery = false, fieldBreak = false, waitOnRequest = false, showerInterior = false,
        washDressing = false, mending = false, protectsCheckIn = false, sharedDevice = false, passengerPose = false,
        nativeCareModule = false, diaryObservation = false },
    { id = "wash_bandage", family = "washing", module = "BandageWash",
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, coolingMs = false, probe = false, candidate = false,
        prepare = "prepareCare", prepareOnly = false, timing = false, begin = "startWash",
        complete = "nativeCare", completeFailure = "wash_bandage_commit_failed",
        completionEffects = false,
        approach = "approachWash", pollEarly = false, pollBeforeNative = false,
        poll = false, settleNativeCare = "settleDressingWash", waitComplete = false, fail = false,
        releaseEffects = false, hold = false,
        posture = false, durationKey = false,
        parkingDeparture = false, floorRecovery = false, fieldBreak = false, waitOnRequest = false, showerInterior = false,
        washDressing = true, mending = false, protectsCheckIn = true, sharedDevice = false, passengerPose = false,
        nativeCareModule = "NativeCareActions", diaryObservation = false },
    { id = "shower", family = "washing", module = "NativeCareActions",
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, coolingMs = false, probe = false,
        candidate = candidate { order = 5, factory = "showerActivity" },
        prepare = "prepareShower", prepareOnly = false, timing = false, begin = "startWash",
        complete = "shower", completeFailure = "shower_commit_failed",
        completionEffects = false,
        approach = "approachWash", pollEarly = false, pollBeforeNative = "pollShowerClothes",
        poll = false, settleNativeCare = "settleShower", waitComplete = false, fail = false,
        releaseEffects = { resources = "restoreShower", skipVisual = true, outfitForSave = "saveShowerOutfit" }, hold = false,
        posture = false, durationKey = false,
        parkingDeparture = false, floorRecovery = false, fieldBreak = false, waitOnRequest = false, showerInterior = true,
        washDressing = false, mending = false, protectsCheckIn = false, sharedDevice = false, passengerPose = false,
        nativeCareModule = false, diaryObservation = false },

    { id = "tv_watch", family = "media", module = "TVWatching",
        visual = false, restPosture = false, sleepInterruptible = true, seatedTask = false,
        coolingKey = "tv_watch", coolingMs = 240000, probe = { key = "downtime_tv_probe", intervalMs = 12000 },
        candidate = candidate { order = 17, factory = "tv", gate = "mediaGate", cool = true, hint = "tv",
            pending = "tvSeatPendingUntil", alternatives = { "sit" } },
        prepare = false, prepareOnly = false, timing = "timeMedia", begin = "startTV",
        complete = "television", completeFailure = "tv_view_verification_failed",
        completionEffects = false,
        approach = false, pollEarly = false, pollBeforeNative = false,
        poll = "pollTelevision", settleNativeCare = false, waitComplete = false, fail = false,
        releaseEffects = false, hold = { conversation = "tvReply" },
        posture = false, durationKey = false,
        parkingDeparture = false, floorRecovery = false, fieldBreak = false, waitOnRequest = false, showerInterior = false,
        washDressing = false, mending = false, protectsCheckIn = false, sharedDevice = true, passengerPose = false,
        nativeCareModule = false, diaryObservation = false },
    { id = "radio_listen", family = "media", module = "RadioListening",
        visual = false, restPosture = false, sleepInterruptible = true, seatedTask = false,
        coolingKey = "radio_listen", coolingMs = 360000, probe = radioProbe,
        candidate = candidate { order = 18, factory = "radio", gate = "mediaGate", cool = true, hint = "radio",
            pending = "radioSeatPendingUntil", setupCooling = "radio_setup",
            alternatives = { "sit", "radio_setup" } },
        prepare = false, prepareOnly = false, timing = "timeMedia", begin = "startRadioListen",
        complete = "radioListen", completeFailure = "radio_listen_verification_failed",
        completionEffects = { afterFactTime = "recordRadioListening" },
        approach = false, pollEarly = false, pollBeforeNative = false,
        poll = "pollRadioListen", settleNativeCare = false, waitComplete = false, fail = false,
        releaseEffects = false, hold = false,
        posture = false, durationKey = false,
        parkingDeparture = false, floorRecovery = false, fieldBreak = false, waitOnRequest = false, showerInterior = false,
        washDressing = false, mending = false, protectsCheckIn = false, sharedDevice = true, passengerPose = false,
        nativeCareModule = false, diaryObservation = false },
    { id = "radio_setup", family = "media", module = "RadioListening",
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = "radio_setup", coolingMs = 120000, probe = radioProbe, candidate = false,
        prepare = false, prepareOnly = false, timing = false, begin = "startRadioSetup",
        complete = "radioSetup", completeFailure = "radio_setup_verification_failed",
        completionEffects = false,
        approach = false, pollEarly = false, pollBeforeNative = false,
        poll = "pollRadioSetup", settleNativeCare = false, waitComplete = false, fail = false,
        releaseEffects = false, hold = false,
        posture = false, durationKey = false,
        parkingDeparture = false, floorRecovery = false, fieldBreak = false, waitOnRequest = false, showerInterior = false,
        washDressing = false, mending = false, protectsCheckIn = false, sharedDevice = false, passengerPose = false,
        nativeCareModule = false, diaryObservation = false },
    { id = "computer_use", family = "media", module = "ComputerUse",
        visual = true, restPosture = false, sleepInterruptible = true, seatedTask = false,
        coolingKey = "computer_use", coolingMs = 600000, probe = { key = "downtime_computer_probe", intervalMs = 15000 },
        candidate = candidate { order = 10, factory = "computer", gate = "computerGate", cool = true },
        prepare = false, prepareOnly = false, timing = false, begin = "startComputer",
        complete = "computer", completeFailure = "computer_verification_failed",
        completionEffects = false,
        approach = false, pollEarly = false, pollBeforeNative = false,
        poll = "pollComputer", settleNativeCare = false, waitComplete = false, fail = "retryComputer",
        releaseEffects = { beforeReservations = "releaseComputer" }, hold = false,
        posture = false, durationKey = false,
        parkingDeparture = false, floorRecovery = false, fieldBreak = false, waitOnRequest = false, showerInterior = false,
        washDressing = false, mending = false, protectsCheckIn = false, sharedDevice = false, passengerPose = false,
        nativeCareModule = false, diaryObservation = false },

    { id = "read", family = "reading_and_writing", module = false,
        visual = true, restPosture = false, sleepInterruptible = true, seatedTask = true,
        coolingKey = false, coolingMs = false, probe = false,
        candidate = candidate { order = 8, factory = "reading", items = true, repeatCooldown = true,
            alternatives = { "sit" } },
        prepare = "prepareRead", prepareOnly = false, timing = "timeRead", begin = "startRead",
        complete = "read", completeFailure = "read_verification_failed",
        completionEffects = { afterFact = "speakReadingMilestone" },
        approach = "approachRead", pollEarly = false, pollBeforeNative = false,
        poll = false, settleNativeCare = false, waitComplete = false, fail = false,
        releaseEffects = false, hold = { yieldForDelivery = true, conversation = "seatedReply" },
        posture = false, durationKey = false,
        parkingDeparture = true, floorRecovery = false, fieldBreak = false, waitOnRequest = false, showerInterior = false,
        washDressing = false, mending = false, protectsCheckIn = false, sharedDevice = false, passengerPose = true,
        nativeCareModule = false, diaryObservation = { scene = "reading", importance = 14, observe = "item" } },
    { id = "write_diary", family = "reading_and_writing", module = "Diary",
        visual = true, restPosture = false, sleepInterruptible = true, seatedTask = true,
        coolingKey = false, coolingMs = false, probe = false,
        candidate = candidate { order = 22, factory = "diary", gate = "diaryGate" },
        prepare = false, prepareOnly = false, timing = false, begin = false,
        complete = "writeDiary", completeFailure = "diary_commit_failed",
        completionEffects = false,
        approach = false, pollEarly = false, pollBeforeNative = false,
        poll = false, settleNativeCare = false, waitComplete = false, fail = false,
        releaseEffects = { after = "abandonDiary" }, hold = false,
        posture = false, durationKey = false,
        parkingDeparture = true, floorRecovery = false, fieldBreak = false, waitOnRequest = false, showerInterior = false,
        washDressing = false, mending = false, protectsCheckIn = false, sharedDevice = false, passengerPose = false,
        nativeCareModule = false, diaryObservation = false },

    { id = "study_corpse", family = "the_dead", module = "DowntimeStudy",
        visual = true, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, coolingMs = false, probe = false,
        candidate = candidate { order = 19, factory = "study" },
        prepare = false, prepareOnly = false, timing = false, begin = "startStudy",
        complete = "accepted", completeFailure = "study_verification_failed",
        completionEffects = { beforeDiary = "finishStudy" },
        approach = "approachStudy", pollEarly = false, pollBeforeNative = false,
        poll = false, settleNativeCare = false, waitComplete = false, fail = false,
        releaseEffects = false, hold = false,
        posture = false, durationKey = "downtimeStudyMs",
        parkingDeparture = false, floorRecovery = false, fieldBreak = false, waitOnRequest = false, showerInterior = false,
        washDressing = false, mending = false, protectsCheckIn = false, sharedDevice = false, passengerPose = false,
        nativeCareModule = false, diaryObservation = { scene = "study", importance = 26, observe = "outfit" } },
    { id = "pay_respects", family = "the_dead", module = "DowntimeRespect",
        visual = true, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, coolingMs = false, probe = false,
        candidate = candidate { order = 20, factory = "respects" },
        prepare = false, prepareOnly = false, timing = false, begin = "startRespect",
        complete = "accepted", completeFailure = "respects_verification_failed",
        completionEffects = { beforeDiary = "finishRespect", diaryMemento = "respectMemento" },
        approach = "approachRespect", pollEarly = false, pollBeforeNative = false,
        poll = false, settleNativeCare = false, waitComplete = false, fail = false,
        releaseEffects = false, hold = false,
        posture = false, durationKey = "downtimeRespectMs",
        parkingDeparture = false, floorRecovery = false, fieldBreak = false, waitOnRequest = false, showerInterior = false,
        washDressing = false, mending = false, protectsCheckIn = false, sharedDevice = false, passengerPose = false,
        nativeCareModule = false, diaryObservation = { scene = "respects", importance = 36, observe = "memento" } },

    { id = "repair", family = "chores", module = "NativeCareActions",
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = "repair", coolingMs = 180000, probe = false,
        candidate = candidate { order = 6, factory = "repairActivity", gate = "repairGate", inventoryCooldown = true },
        prepare = "prepareCare", prepareOnly = false, timing = false, begin = "startCare",
        complete = "nativeCare", completeFailure = "repair_commit_failed",
        completionEffects = { afterFact = "recordRepair", customCooldown = true },
        approach = false, pollEarly = false, pollBeforeNative = false,
        poll = false, settleNativeCare = false, waitComplete = false, fail = false,
        releaseEffects = false, hold = false,
        posture = false, durationKey = false,
        parkingDeparture = false, floorRecovery = false, fieldBreak = false, waitOnRequest = false, showerInterior = false,
        washDressing = false, mending = false, protectsCheckIn = false, sharedDevice = false, passengerPose = false,
        nativeCareModule = false, diaryObservation = { scene = "repair", importance = 16, observe = "item" } },
    { id = "craft_supply", family = "chores", module = "NativeCareActions",
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, coolingMs = false, probe = false,
        candidate = candidate { order = 9, factory = "craft", items = true },
        prepare = "prepareCare", prepareOnly = false, timing = false, begin = "startCare",
        complete = "craft", completeFailure = "craft_commit_failed",
        completionEffects = false,
        approach = false, pollEarly = false, pollBeforeNative = false,
        poll = false, settleNativeCare = false, waitComplete = false, fail = false,
        releaseEffects = false, hold = false,
        posture = false, durationKey = false,
        parkingDeparture = false, floorRecovery = false, fieldBreak = false, waitOnRequest = false, showerInterior = false,
        washDressing = false, mending = false, protectsCheckIn = false, sharedDevice = false, passengerPose = false,
        nativeCareModule = false, diaryObservation = false },
    { id = "patch", family = "chores", module = "Tailoring",
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, coolingMs = false, probe = false,
        candidate = candidate { order = 7, factory = "tailoring", gate = "tailoringGate", ambientOnly = true },
        prepare = "preparePatch", prepareOnly = false, timing = false, begin = "startPatch",
        complete = "nativeCare", completeFailure = "mending_verification_failed",
        completionEffects = { beforeDiary = "finishMending" },
        approach = false, pollEarly = false, pollBeforeNative = "pollMendingSupplies",
        poll = false, settleNativeCare = false, waitComplete = false, fail = false,
        releaseEffects = { resources = "releaseMending" }, hold = false,
        posture = false, durationKey = false,
        parkingDeparture = false, floorRecovery = false, fieldBreak = false, waitOnRequest = false, showerInterior = false,
        washDressing = false, mending = true, protectsCheckIn = false, sharedDevice = false, passengerPose = false,
        nativeCareModule = "NativeCareActions", diaryObservation = false },
    { id = "clean_base", family = "chores", module = false,
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = "clean_base", coolingMs = 45000, probe = { key = "downtime_clean_probe", intervalMs = 15000 },
        candidate = candidate { order = 14, factory = "clean", gate = "cleanGate" },
        prepare = false, prepareOnly = false, timing = false, begin = "startClean",
        complete = "clean", completeFailure = "clean_base_verification_failed",
        completionEffects = { result = "sayCleaningDone" },
        approach = "approachClean", pollEarly = false, pollBeforeNative = false,
        poll = false, settleNativeCare = false, waitComplete = false, fail = "retryCleaning",
        releaseEffects = { resources = "releaseCleaning", pendingLimitMs = 30000 }, hold = { sameCleanJob = true },
        posture = false, durationKey = false,
        parkingDeparture = false, floorRecovery = false, fieldBreak = false, waitOnRequest = false, showerInterior = false,
        washDressing = false, mending = false, protectsCheckIn = false, sharedDevice = false, passengerPose = false,
        nativeCareModule = false, diaryObservation = false },
    { id = "tidy_camp", family = "chores", module = false,
        visual = true, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = "tidy_camp", coolingMs = 600000, probe = { key = "downtime_tidy_probe", intervalMs = 15000 },
        candidate = candidate { order = 13, factory = "tidy", gate = "probe", cool = true },
        prepare = false, prepareOnly = false, timing = false, begin = "startTidy",
        complete = "tidy", completeFailure = "tidy_camp_verification_failed",
        completionEffects = false,
        approach = "approachTidy", pollEarly = false, pollBeforeNative = false,
        poll = false, settleNativeCare = false, waitComplete = false, fail = false,
        releaseEffects = false, hold = false,
        posture = false, durationKey = false,
        parkingDeparture = false, floorRecovery = false, fieldBreak = false, waitOnRequest = false, showerInterior = false,
        washDressing = false, mending = false, protectsCheckIn = false, sharedDevice = false, passengerPose = false,
        nativeCareModule = false, diaryObservation = false },
    { id = "gear_check", family = "chores", module = false,
        visual = true, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = "gear_check", coolingMs = 180000, probe = false,
        candidate = candidate { order = 11, factory = "gear", cool = true },
        prepare = false, prepareOnly = false, timing = false, begin = false,
        complete = "gearCheck", completeFailure = "gear_check_verification_failed",
        completionEffects = false,
        approach = false, pollEarly = false, pollBeforeNative = false,
        poll = false, settleNativeCare = false, waitComplete = false, fail = false,
        releaseEffects = false, hold = false,
        posture = false, durationKey = false,
        parkingDeparture = false, floorRecovery = false, fieldBreak = false, waitOnRequest = false, showerInterior = false,
        washDressing = false, mending = false, protectsCheckIn = false, sharedDevice = false, passengerPose = false,
        nativeCareModule = false, diaryObservation = false },
    { id = "radio_check", family = "chores", module = false,
        visual = true, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = "radio_check", coolingMs = 600000, probe = false,
        candidate = candidate { order = 12, factory = "radioCheck", gate = "radioCheckGate" },
        prepare = false, prepareOnly = false, timing = false, begin = false,
        complete = "radioCheck", completeFailure = "radio_check_verification_failed",
        completionEffects = { afterFactTime = "recordRadioCheck" },
        approach = false, pollEarly = false, pollBeforeNative = false,
        poll = false, settleNativeCare = false, waitComplete = false, fail = false,
        releaseEffects = false, hold = false,
        posture = false, durationKey = false,
        parkingDeparture = false, floorRecovery = false, fieldBreak = false, waitOnRequest = false, showerInterior = false,
        washDressing = false, mending = false, protectsCheckIn = false, sharedDevice = false, passengerPose = false,
        nativeCareModule = false, diaryObservation = false },

    { id = "smoke_break", family = "habits", module = "Habits",
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, coolingMs = false, probe = false,
        candidate = candidate { order = 2, factory = "habit", early = "requestedHabit", gate = "habitGate",
            ambientOnly = true, alternatives = { "drink_break" } },
        prepare = false, prepareOnly = false, timing = false, begin = "startHabit",
        complete = false, completeFailure = false,
        completionEffects = false,
        approach = false, pollEarly = "pollHabit", pollBeforeNative = false,
        poll = false, settleNativeCare = false, waitComplete = false, fail = false,
        releaseEffects = { owner = "cancelHabit" }, hold = { claimCamp = "claimHabitCamp" },
        posture = false, durationKey = false,
        parkingDeparture = false, floorRecovery = false, fieldBreak = true, waitOnRequest = true, showerInterior = false,
        washDressing = false, mending = false, protectsCheckIn = false, sharedDevice = false, passengerPose = false,
        nativeCareModule = false, diaryObservation = false },
    { id = "drink_break", family = "habits", module = "Habits",
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, coolingMs = false, probe = false, candidate = false,
        prepare = false, prepareOnly = false, timing = false, begin = "startHabit",
        complete = false, completeFailure = false,
        completionEffects = false,
        approach = false, pollEarly = "pollHabit", pollBeforeNative = false,
        poll = false, settleNativeCare = false, waitComplete = false, fail = false,
        releaseEffects = { owner = "cancelHabit" }, hold = { claimCamp = "claimHabitCamp" },
        posture = false, durationKey = false,
        parkingDeparture = false, floorRecovery = false, fieldBreak = false, waitOnRequest = true, showerInterior = false,
        washDressing = false, mending = false, protectsCheckIn = false, sharedDevice = false, passengerPose = false,
        nativeCareModule = false, diaryObservation = false },

    { id = "leader_check_in", family = "other", module = false,
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = "leader_check_in", coolingMs = 720000, probe = false,
        candidate = candidate { order = 1, factory = "leader", early = "requestedLeader" },
        prepare = false, prepareOnly = false, timing = false, begin = "startLeaderCheckIn",
        complete = "leaderCheckIn", completeFailure = "leader_check_in_reply_failed",
        completionEffects = { afterFact = "recordLeaderCheckIn" },
        approach = false, pollEarly = false, pollBeforeNative = false,
        poll = "pollLeaderVisit", settleNativeCare = false, waitComplete = false, fail = "retryLeader",
        releaseEffects = false, hold = false,
        posture = false, durationKey = false,
        parkingDeparture = false, floorRecovery = false, fieldBreak = false, waitOnRequest = false, showerInterior = false,
        washDressing = false, mending = false, protectsCheckIn = false, sharedDevice = false, passengerPose = false,
        nativeCareModule = false, diaryObservation = false },
    { id = "window_watch", family = "other", module = false,
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = "window_watch", coolingMs = 180000, probe = { key = "downtime_window_probe", intervalMs = 12000 },
        candidate = candidate { order = 16, factory = "window", gate = "probe", cool = true },
        prepare = false, prepareOnly = false, timing = false, begin = "startWindow",
        complete = "window", completeFailure = "window_watch_verification_failed",
        completionEffects = { afterResult = "restoreWindowCrouch" },
        approach = "approachWindow", pollEarly = false, pollBeforeNative = false,
        poll = false, settleNativeCare = false, waitComplete = false, fail = false,
        releaseEffects = { resources = "releaseWindow" }, hold = false,
        posture = false, durationKey = false,
        parkingDeparture = false, floorRecovery = false, fieldBreak = false, waitOnRequest = false, showerInterior = false,
        washDressing = false, mending = false, protectsCheckIn = false, sharedDevice = false, passengerPose = false,
        nativeCareModule = false, diaryObservation = false },
    { id = "weather_recovery", family = "other", module = "NativeCareActions",
        visual = true, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = "weather_recovery", coolingMs = 120000, probe = false,
        candidate = candidate { order = 15, factory = "weather", cool = true },
        prepare = "prepareCare", prepareOnly = false, timing = false, begin = "startCare",
        complete = "weather", completeFailure = "weather_recovery_verification_failed",
        completionEffects = { beforeFactTime = "recordWeather" },
        approach = false, pollEarly = false, pollBeforeNative = false,
        poll = false, settleNativeCare = false, waitComplete = false, fail = false,
        releaseEffects = false, hold = false,
        posture = false, durationKey = false,
        parkingDeparture = false, floorRecovery = false, fieldBreak = false, waitOnRequest = false, showerInterior = false,
        washDressing = false, mending = false, protectsCheckIn = false, sharedDevice = false, passengerPose = false,
        nativeCareModule = false, diaryObservation = false },
    { id = "workout", family = "other", module = "NativeWorkout",
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, coolingMs = false, probe = false,
        candidate = candidate { order = 21, factory = "workoutActivity", gate = "workoutGate" },
        prepare = false, prepareOnly = false, timing = false, begin = "startWorkout",
        complete = "workout", completeFailure = "workout_verification_failed",
        completionEffects = false,
        approach = "approachWorkout", pollEarly = false, pollBeforeNative = false,
        poll = false, settleNativeCare = false, waitComplete = false, fail = false,
        releaseEffects = { owner = "cancelWorkout" }, hold = false,
        posture = false, durationKey = false,
        parkingDeparture = false, floorRecovery = false, fieldBreak = false, waitOnRequest = false, showerInterior = false,
        washDressing = false, mending = false, protectsCheckIn = false, sharedDevice = false, passengerPose = false,
        nativeCareModule = false, diaryObservation = { scene = "workout", importance = 14, observe = false } },
    { id = "replace_bandage", family = "other", module = "Medical",
        visual = false, restPosture = false, sleepInterruptible = false, seatedTask = false,
        coolingKey = false, coolingMs = false, probe = false,
        candidate = candidate { order = 3, factory = "bandage" },
        prepare = "prepareReplacement", prepareOnly = true, timing = false, begin = false,
        complete = false, completeFailure = false,
        completionEffects = false,
        approach = false, pollEarly = false, pollBeforeNative = false,
        poll = false, settleNativeCare = false, waitComplete = false, fail = false,
        releaseEffects = false, hold = false,
        posture = false, durationKey = false,
        parkingDeparture = false, floorRecovery = false, fieldBreak = false, waitOnRequest = false, showerInterior = false,
        washDressing = false, mending = false, protectsCheckIn = false, sharedDevice = false, passengerPose = false,
        nativeCareModule = false, diaryObservation = false },
}

Activities.contract.prepare = "Preparation before reservation, or false."
Activities.contract.prepareOnly = "Whether preparation completes the actor's entry request."
Activities.contract.timing = "Timing after reservation, or false."
Activities.contract.begin = "Activity-specific work after supervisor ownership, or false."
Activities.contract.complete = "Verification of the exact completed activity, or false."
Activities.contract.completeFailure = "Preserved reason for a rejected completion, or false."
Activities.contract.completionEffects = "Optional effects around shared completion stages, or false."

Activities.contract.approach = "Native approach and entry after polling, or false."
Activities.contract.pollEarly = "Activity polling before other work can run, or false."
Activities.contract.pollBeforeNative = "Activity polling before the shared native lease check, or false."
Activities.contract.poll = "Activity polling after the shared native lease check, or false."
Activities.contract.settleNativeCare = "Settlement of a verified native care action, or false."
Activities.contract.waitComplete = "Completion for an activity with its own wait policy, or false."
Activities.contract.fail = "Cooldown or recovery updates before failed work releases, or false."
Activities.contract.releaseEffects = "Ordered cleanup and save hooks around shared resource release, or false."
Activities.contract.hold = "Camp work, deliveries and conversation allowed during this activity, or false."
Activities.contract.posture = "Native rest posture, or false."
Activities.contract.durationKey = "Configuration key for the visual duration, or false for the default."
Activities.contract.parkingDeparture = "May stand up after the vehicle arrives at camp."
Activities.contract.floorRecovery = "Can be requested for immediate stamina recovery."
Activities.contract.fieldBreak = "May wait for the leader to pause during a field break."
Activities.contract.waitOnRequest = "Continues settling for an explicitly requested habit at home."
Activities.contract.showerInterior = "Uses the exact interior tile of the shower."
Activities.contract.washDressing = "Washes a dressing into its original inventory."
Activities.contract.mending = "Works on the exact set of reserved garments."
Activities.contract.protectsCheckIn = "Prevents an unrelated leader check-in."
Activities.contract.sharedDevice = "Leaves an audible device unreserved."
Activities.contract.passengerPose = "Can run while seated as a passenger."

Activities.contract.nativeCareModule = "Additional owner of the stock care action, or false."
Activities.contract.diaryObservation = "Private diary scene recorded after verification, or false."

local byId = {}
Activities.rows = {}
Activities.visualActivities, Activities.restPostures, Activities.sleepInterruptible = {}, {}, {}
Activities.seatedTasks, Activities.earlyCandidate, Activities.coolingIntervals = {}, {}, {}
Activities.candidateProviders, Activities.inventoryRequests = {}, {}
Activities.chairOffer, Activities.bedOffer, Activities.floorOffer = {}, {}, {}
Activities.repeatOfferCooldown, Activities.followOfferCooldown = {}, {}

function Activities.of(activity)
    if type(activity) ~= "table" then return nil end
    local id = rawget(activity, "kind")
    if type(id) ~= "string" then return nil end
    return byId[id]
end

-- Compatibility lookups accept raw requested kinds and old facts. A live
-- activity uses its bound definition. Inspecting a save never binds a row.
function Activities.forRequest(kind)
    return byId[kind]
end

function Activities.current(activity)
    if type(activity) ~= "table" then return nil end
    if activity.definition ~= nil then return activity.definition end
    return Activities.of(activity)
end

function Activities.posture(kind)
    local row = kind == Activities.bedRequest and kind or byId[kind]
    return row and row.posture or false
end

function Activities.activityPosture(activity)
    local row = Activities.current(activity)
    return row and row.posture or false
end

function Activities.durationKey(kind)
    local row = byId[kind]
    return row and row.durationKey or "downtimeActivityMs"
end

function Activities.bindActivity(activity)
    if activity and activity.definition == nil then
        activity.definition = Activities.of(activity) or false
    end
    return activity
end


local Registry = {
    originals = {}, bindings = {}, candidateHandlers = false,
    declared = {}, builtins = {}, cooling = {}, rejected = {}, sealed = false,
}

function Registry.word(value)
    return type(value) == "string" and #value > 0 and #value <= 96
end

function Activities.isAddonId(id)
    local stable = LivingFellows.StableValue
    return stable and stable.isAddonKind(id) or false
end

function Registry.positive(value)
    return type(value) == "number" and value > 0 and value < math.huge and value % 1 == 0
end

function Registry.hook(value)
    return value == false or type(value) == "function" or Registry.word(value)
end

function Registry.copy(value, depth)
    if type(value) ~= "table" then return value end
    if depth > 5 or getmetatable(value) ~= nil then return nil end
    local result, count = {}, 0
    for key, child in pairs(value) do
        count = count + 1
        if count > 64 or (type(key) ~= "number" and not Registry.word(key)) then return nil end
        local stored = Registry.copy(child, depth + 1)
        if stored == nil then return nil end
        result[key] = stored
    end
    return result
end

Registry.hooks = {
    prepare = true, timing = true, begin = true, complete = true, approach = true,
    pollEarly = true, pollBeforeNative = true, poll = true, settleNativeCare = true,
    waitComplete = true, fail = true,
}

Registry.effectRules = {
    completionEffects = {
        beforeFollowExit = Registry.hook, keepSeat = Registry.hook, beforeDiary = Registry.hook, diaryMemento = Registry.hook,
        beforeFactTime = Registry.hook, afterFactTime = Registry.hook, afterFact = Registry.hook, result = Registry.hook, afterResult = Registry.hook,
        seatPendingField = "map", customCooldown = "boolean",
    },
    releaseEffects = {
        route = Registry.hook, resources = Registry.hook, beforeReservations = Registry.hook, after = Registry.hook,
        owner = Registry.hook, outfitForSave = Registry.hook, skipVisual = "boolean", pendingLimitMs = Registry.positive,
    },
    hold = {
        yieldForDelivery = "boolean", keepCampLease = "boolean", sameCleanJob = "boolean",
        claimCamp = Registry.hook, conversation = Registry.hook,
    },
}

Registry.booleanFields = {
    visual = true, restPosture = true, sleepInterruptible = true, seatedTask = true, prepareOnly = true,
    parkingDeparture = true, floorRecovery = true, fieldBreak = true, waitOnRequest = true,
    showerInterior = true, washDressing = true, mending = true, protectsCheckIn = true,
    sharedDevice = true, passengerPose = true,
}

Registry.candidateFields = {
    order = Registry.positive, factory = Registry.hook, gate = Registry.hook, early = Registry.word, alternatives = "list",
    ambientOnly = "boolean", items = "boolean", inventoryCooldown = "boolean", cool = "boolean",
    hint = Registry.word, pending = Registry.word, setupCooling = Registry.word, seat = Registry.word,
    repeatCooldown = "boolean", followCooldown = "boolean",
}

function Registry.allowed(value, rule)
    if type(rule) == "function" then return rule(value) end
    if rule == "map" and type(value) == "table" then
        for key, text in pairs(value) do
            if not Registry.word(key) or not Registry.word(text) then return false end
        end
        return true
    end
    if rule == "list" and type(value) == "table" then
        local count = 0
        for index, text in pairs(value) do
            if not Registry.positive(index) or index > #value or not Registry.word(text) then return false end
            count = count + 1
        end
        return count == #value
    end
    return type(value) == rule
end

function Registry.definitionFields(row)
    for key, value in pairs(row) do
        if not Activities.contract[key] then return false, key end
        if Registry.booleanFields[key] and type(value) ~= "boolean" then return false, key end
        if Registry.hooks[key] and not Registry.hook(value) then return false, key end
        if Registry.effectRules[key] and value ~= false then
            if type(value) ~= "table" then return false, key end
            for field, setting in pairs(value) do
                if not Registry.allowed(setting, Registry.effectRules[key][field]) then return false, key .. "." .. field end
            end
        end
    end
    for key in pairs(Activities.contract) do
        if row[key] == nil then return false, key end
    end
    return true
end

function Registry.descriptorsValid(row)
    if not Registry.word(row.id) or (#row.id > 32 and not Activities.isAddonId(row.id))
        or not Registry.word(row.family) then return false, "identity" end
    for _, field in ipairs({ "module", "nativeCareModule", "durationKey", "completeFailure", "coolingKey" }) do
        if row[field] ~= false and not Registry.word(row[field]) then return false, field end
    end
    if row.coolingKey and not Registry.positive(row.coolingMs) or not row.coolingKey and row.coolingMs ~= false then
        return false, "coolingMs"
    end
    local existingCooling = Activities.coolingIntervals[row.coolingKey]
    if existingCooling and row.coolingMs ~= existingCooling then return false, "coolingMs" end
    if row.posture ~= false and row.posture ~= "bed" and row.posture ~= "ground" and row.posture ~= "furniture" then
        return false, "posture"
    end
    if row.prepareOnly and not row.prepare then return false, "prepare" end
    if (row.complete ~= false) ~= (row.completeFailure ~= false) then return false, "completeFailure" end
    if row.probe ~= false then
        if type(row.probe) ~= "table" or not Registry.word(row.probe.key) or not Registry.positive(row.probe.intervalMs) then
            return false, "probe"
        end
        for field in pairs(row.probe) do
            if field ~= "key" and field ~= "intervalMs" then return false, "probe." .. field end
        end
    end
    if row.diaryObservation ~= false then
        local diary = row.diaryObservation
        if type(diary) ~= "table" or not Registry.word(diary.scene) or not Registry.positive(diary.importance)
            or diary.observe ~= false and diary.observe ~= "item"
                and diary.observe ~= "outfit" and diary.observe ~= "memento" then
            return false, "diaryObservation"
        end
        for field in pairs(diary) do
            if field ~= "scene" and field ~= "importance" and field ~= "observe" then
                return false, "diaryObservation." .. field
            end
        end
    end
    return true
end

function Registry.candidateValid(row)
    local policy = row.candidate
    if policy == false then return true end
    if type(policy) ~= "table" then return false, "candidate" end
    for field, rule in pairs(Registry.candidateFields) do
        if policy[field] == nil or policy[field] ~= false and not Registry.allowed(policy[field], rule) then
            return false, "candidate." .. field
        end
    end
    for field in pairs(policy) do
        if not Registry.candidateFields[field] then return false, "candidate." .. field end
    end
    if (policy.order ~= false) ~= (policy.factory ~= false) then return false, "candidate.factory" end
    if policy.seat and policy.seat ~= "chair" and policy.seat ~= "bed" and policy.seat ~= "floor" then
        return false, "candidate.seat"
    end
    if policy.setupCooling and not Registry.cooling[policy.setupCooling] then return false, "candidate.setupCooling" end
    if policy.inventoryCooldown and Activities.inventoryWithCooldown then return false, "candidate.inventoryCooldown" end
    for _, alternative in ipairs(policy.alternatives or {}) do
        if alternative ~= row.id and not Registry.builtins[alternative] and not byId[alternative] then
            return false, "candidate.alternatives"
        end
        local early = Activities.earlyCandidate[alternative]
        if policy.early and early and early ~= policy.early then return false, "candidate.early" end
    end
    if policy.order then
        for _, stage in ipairs(Activities.candidateProviders) do
            if stage.row.candidate.order == policy.order then return false, "candidate.order" end
        end
    end
    return true
end

function Registry.resolve(handlers, value)
    if value == false or type(value) == "function" then return value end
    local callback = handlers[value]
    if type(callback) == "function" then return callback end
    return nil
end

function Registry.resolveEffects(handlers, spec)
    if spec == false then return false end
    local effects = {}
    for name, value in pairs(spec) do
        local resolved = value
        if type(value) == "string" then resolved = Registry.resolve(handlers, value) end
        if resolved == nil then return nil end
        effects[name] = resolved
    end
    return effects
end

-- Keep the authored symbols so a controller reload can rebind named callbacks.
function Activities.bindHooks(field, handlers)
    Registry.bindings[field] = handlers
    for _, row in ipairs(Activities.rows) do
        local symbol = Registry.originals[row.id][field]
        local callback = Registry.resolve(handlers, symbol)
        assert(callback ~= nil, "Missing downtime hook " .. tostring(symbol))
        row[field] = callback
    end
end

function Activities.bindEffectHooks(field, handlers)
    Registry.bindings[field] = handlers
    for _, row in ipairs(Activities.rows) do
        local effects = Registry.resolveEffects(handlers, Registry.originals[row.id][field])
        assert(effects ~= nil, "Missing downtime effect hook for " .. row.id .. "." .. field)
        row[field] = effects
    end
end

function Activities.bindCandidateProviders(handlers)
    Registry.candidateHandlers = handlers
    for order, policy in ipairs(Activities.candidateProviders) do
        local gate, produce = Registry.resolve(handlers, policy.gate), Registry.resolve(handlers, policy.factory)
        assert(gate ~= nil and produce, "Missing downtime candidate hook for " .. policy.row.id)
        handlers[order] = { policy = policy, gate = gate, produce = produce }
    end
end

function Registry.knownHook(field, value, handlers)
    if type(value) ~= "string" then return true end
    if handlers then return Registry.resolve(handlers, value) ~= nil end
    return Registry.declared[field] and Registry.declared[field][value] == true
end

function Registry.resolveDefinition(spec)
    local row = {}
    for field, value in pairs(spec) do
        local handlers = Registry.bindings[field]
        if Registry.hooks[field] then
            if not Registry.knownHook(field, value, handlers) then return nil, field end
            if handlers then value = Registry.resolve(handlers, value) end
        elseif Registry.effectRules[field] and value then
            for _, setting in pairs(value) do
                if not Registry.knownHook(field, setting, handlers) then return nil, field end
            end
            if handlers then value = Registry.resolveEffects(handlers, value) end
        end
        row[field] = value
    end
    local policy = row.candidate
    if policy and not Registry.knownHook("candidate.early", policy.early, Registry.candidateHandlers) then
        return nil, "candidate.early"
    end
    if policy and policy.order then
        for _, field in ipairs({ "gate", "factory" }) do
            if not Registry.knownHook("candidate." .. field, policy[field], Registry.candidateHandlers) then
                return nil, "candidate." .. field
            end
        end
    end
    return row
end

function Registry.publishCandidate(row)
    local policy, id = row.candidate, row.id
    if not policy then return end
    if policy.seat == "chair" then Activities.chairOffer[id] = true end
    if policy.seat == "bed" then Activities.bedOffer[id] = true end
    if policy.seat == "floor" then Activities.floorOffer[id] = true end
    if policy.repeatCooldown then Activities.repeatOfferCooldown[id] = true end
    if policy.followCooldown then Activities.followOfferCooldown[id] = true end
    if policy.early then
        Activities.earlyCandidate[id] = policy.early
        for _, alternative in ipairs(policy.alternatives or {}) do Activities.earlyCandidate[alternative] = policy.early end
    end
    if not policy.order then return end
    local requests = {}
    if not policy.ambientOnly then
        requests[id] = true
        for _, alternative in ipairs(policy.alternatives or {}) do requests[alternative] = true end
    end
    local stage = {
        row = row, requests = requests, gate = policy.gate, factory = policy.factory,
        cool = policy.cool, hint = policy.hint, pending = policy.pending,
        setupCooling = policy.setupCooling and Registry.cooling[policy.setupCooling] or false,
    }
    local index = #Activities.candidateProviders + 1
    while index > 1 and policy.order < Activities.candidateProviders[index - 1].row.candidate.order do
        index = index - 1
    end
    table.insert(Activities.candidateProviders, index, stage)
    if policy.inventoryCooldown then Activities.inventoryWithCooldown = stage end
    if policy.items then
        for kind in pairs(requests) do Activities.inventoryRequests[kind] = true end
    end
    if Registry.candidateHandlers then Activities.bindCandidateProviders(Registry.candidateHandlers) end
end

function Registry.reject(id, reason, field)
    local name = Registry.word(id) and id or "<invalid>"
    local key = name .. ":" .. reason .. ":" .. (field or "")
    if not Registry.rejected[key] then
        Registry.rejected[key] = true
        if type(print) == "function" then
            pcall(print, "[LivingFellows][downtime] refused " .. key)
        end
    end
    return false, reason, field
end

function Activities.add(definition)
    if Registry.sealed then return false, "activities_sealed" end
    if type(definition) ~= "table" then return Registry.reject(nil, "activity_definition_invalid") end
    local spec = Registry.copy(definition, 0)
    if not spec then return Registry.reject(nil, "activity_definition_invalid") end
    local id = spec.id
    if Registry.word(id) and byId[id] then return Registry.reject(id, "activity_id_taken") end
    local okay, field = Registry.definitionFields(spec)
    if okay then okay, field = Registry.descriptorsValid(spec) end
    if okay then okay, field = Registry.candidateValid(spec) end
    if not okay then return Registry.reject(id, "activity_field_invalid", field) end
    local row
    row, field = Registry.resolveDefinition(spec)
    if not row then return Registry.reject(id, "activity_hook_unavailable", field) end

    Registry.originals[id], byId[id] = spec, row
    Activities.rows[#Activities.rows + 1] = row
    if row.visual then Activities.visualActivities[id] = true end
    if row.restPosture then Activities.restPostures[id] = true end
    if row.sleepInterruptible then Activities.sleepInterruptible[id] = true end
    if row.posture == "bed" and not Activities.bedRequest then Activities.bedRequest = row end
    if row.seatedTask then Activities.seatedTasks[id] = true end
    if row.coolingKey then
        Activities.coolingIntervals[row.coolingKey] = row.coolingMs
        Registry.cooling[id] = row.coolingKey
    end
    Registry.publishCandidate(row)
    return true
end

function Activities.addAddon(template, factory)
    local last = Activities.candidateProviders[#Activities.candidateProviders]
    local seat, floor = template.place == "seat", template.place == "floor"
    local cooled = template.cooldownMs > 0
    return Activities.add({
        id = template.kind, family = template.family, module = false,
        visual = false, restPosture = false, sleepInterruptible = true, seatedTask = false,
        coolingKey = cooled and template.kind or false, coolingMs = cooled and template.cooldownMs or false,
        probe = false, candidate = candidate {
            order = last and last.row.candidate.order + 1 or 1,
            factory = factory, ambientOnly = true, cool = cooled,
        },
        prepare = false, prepareOnly = false, timing = false, begin = "startAddon",
        complete = "accepted", completeFailure = "addon_downtime_verification_failed",
        completionEffects = false,
        approach = false, pollEarly = "pollAddon", pollBeforeNative = false, poll = false,
        settleNativeCare = false, waitComplete = false, fail = seat and "coolSeat" or false,
        releaseEffects = {
            owner = "releaseAddon", route = seat and "retireFurniture" or false, skipVisual = true,
        },
        hold = { yieldForDelivery = true, claimCamp = "claimChairCamp" },
        posture = seat and "furniture" or floor and "ground" or false, durationKey = false,
        parkingDeparture = false, floorRecovery = false, fieldBreak = false, waitOnRequest = false,
        showerInterior = false, washDressing = false, mending = false, protectsCheckIn = false,
        sharedDevice = false, passengerPose = false, nativeCareModule = false, diaryObservation = false,
    })
end

function Activities.seal()
    Registry.sealed = true
    return true
end

function Registry.declare(field, value)
    if type(value) ~= "string" then return end
    local names = Registry.declared[field] or {}
    Registry.declared[field] = names
    names[value] = true
end

-- Index immutable authored names first. The radio reading policy refers to a
-- cooldown declared by a later row. Only add publishes and validates a row.
function Registry.loadBuiltins()
    for _, row in ipairs(builtins) do
        Registry.builtins[row.id] = true
        if row.coolingKey then Registry.cooling[row.id] = row.coolingKey end
        for field in pairs(Registry.hooks) do Registry.declare(field, row[field]) end
        for field in pairs(Registry.effectRules) do
            for _, value in pairs(row[field] or {}) do Registry.declare(field, value) end
        end
        if row.candidate then
            Registry.declare("candidate.early", row.candidate.early)
            Registry.declare("candidate.gate", row.candidate.gate)
            Registry.declare("candidate.factory", row.candidate.factory)
        end
    end

    for _, row in ipairs(builtins) do
        local accepted, reason, field = Activities.add(row)
        assert(accepted, row.id .. ": " .. tostring(reason) .. " " .. tostring(field))
    end
end
Registry.loadBuiltins()

return Activities
