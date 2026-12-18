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

Activities.rows = {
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
Activities.visualActivities, Activities.restPostures, Activities.sleepInterruptible = {}, {}, {}
Activities.seatedTasks, Activities.earlyCandidate, Activities.coolingIntervals = {}, {}, {}
Activities.candidateProviders, Activities.inventoryRequests = {}, {}
Activities.chairOffer, Activities.bedOffer, Activities.floorOffer = {}, {}, {}
Activities.repeatOfferCooldown, Activities.followOfferCooldown = {}, {}
for _, row in ipairs(Activities.rows) do
    local id = row.id
    byId[id] = row
    if row.visual then Activities.visualActivities[id] = true end
    if row.restPosture then Activities.restPostures[id] = true end
    if row.sleepInterruptible then Activities.sleepInterruptible[id] = true end
    if row.posture == "bed" then Activities.bedRequest = row end
    if row.seatedTask then Activities.seatedTasks[id] = true end
    if row.coolingKey then Activities.coolingIntervals[row.coolingKey] = row.coolingMs end
end

for _, row in ipairs(Activities.rows) do
    local policy, id = row.candidate, row.id
    if policy then
        if policy.seat == "chair" then Activities.chairOffer[id] = true end
        if policy.seat == "bed" then Activities.bedOffer[id] = true end
        if policy.seat == "floor" then Activities.floorOffer[id] = true end
        if policy.repeatCooldown then Activities.repeatOfferCooldown[id] = true end
        if policy.followCooldown then Activities.followOfferCooldown[id] = true end
        if policy.early then
            Activities.earlyCandidate[id] = policy.early
            for _, alternative in ipairs(policy.alternatives or {}) do
                Activities.earlyCandidate[alternative] = policy.early
            end
        end
        if policy.order then
            local requests = {}
            if not policy.ambientOnly then
                requests[id] = true
                for _, alternative in ipairs(policy.alternatives or {}) do requests[alternative] = true end
            end
            local stage = {
                row = row, requests = requests, gate = policy.gate, factory = policy.factory,
                cool = policy.cool, hint = policy.hint, pending = policy.pending,
                setupCooling = policy.setupCooling and byId[policy.setupCooling].coolingKey or false,
            }
            Activities.candidateProviders[policy.order] = stage
            if policy.inventoryCooldown then Activities.inventoryWithCooldown = stage end
            if policy.items then
                for kind in pairs(requests) do Activities.inventoryRequests[kind] = true end
            end
        end
    end
end

function Activities.bindCandidateProviders(handlers)
    for order, policy in ipairs(Activities.candidateProviders) do
        handlers[order] = {
            policy = policy,
            gate = policy.gate and assert(handlers[policy.gate], policy.gate) or false,
            produce = assert(handlers[policy.factory], policy.factory),
        }
    end
end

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


-- Resolve symbols once at module load. Retaining the original symbols allows
-- a reloaded controller to replace hooks that closed over the earlier state.
local hookSpecs = {}
local function specsFor(field)
    local specs = hookSpecs[field]
    if specs then return specs end
    specs = {}
    for index, row in ipairs(Activities.rows) do specs[index] = row[field] end
    hookSpecs[field] = specs
    return specs
end

local function resolvedHook(handler, name)
    local callback = handler[name]
    assert(type(callback) == "function", "Missing downtime hook " .. name)
    return callback
end

function Activities.bindHooks(field, handlers)
    local specs = specsFor(field)
    for index, row in ipairs(Activities.rows) do
        local name = specs[index]
        row[field] = name and resolvedHook(handlers, name) or false
    end
end

function Activities.bindEffectHooks(field, handlers)
    local specs = specsFor(field)
    for index, row in ipairs(Activities.rows) do
        local spec = specs[index]
        if spec then
            local effects = {}
            for name, value in pairs(spec) do
                effects[name] = type(value) == "string" and resolvedHook(handlers, value) or value
            end
            row[field] = effects
        end
    end
end

return Activities
