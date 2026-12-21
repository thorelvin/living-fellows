-- SPDX-License-Identifier: MIT

local cases = {
    ["k0-actor-action-isolation"] = {
        starters = { "startAnimal" },
        observeReceipts = true,
    },
    ["k0-behaviour-native-clinical-procedures"] = {
        starters = { "startOwnedFirstAid" },
        observeReceipts = true,
    },
    ["k0-behaviour-native-first-aid"] = {
        starters = { "startFirstAid" },
        observeReceipts = true,
        observeHandcraft = true,
        constructors = {
            startFirstAid = { "ISApplyBandage", "ISSplint" },
        },
        followups = {
            cancelFirstAid = { "startFirstAid" },
            firstAidStatus = { "startFirstAid" },
        },
    },
    ["k0-behaviour-native-personal-care"] = {
        starters = { "startAnimal", "startClothing", "startDowntimeAction" },
        observeReceipts = true,
        observeHandcraft = true,
        constructors = {
            startDowntimeAction = { "ISFixAction", "ISRepairClothing", "ISWashYourself", "ISWashClothing", "ISDryMyself", "ISHandcraftAction", "HandcraftLogic" },
        },
    },
    ["k0-behaviour-native-skill-book"] = {
        starters = { "startSkillBookReading" },
        observeReceipts = true,
        observeHandcraft = true,
        constructors = {
            startSkillBookReading = { "ISReadABook" },
        },
    },
    ["k0-behaviour-native-weapon-equip"] = {
        starters = { "startWeaponEquip" },
        observeReceipts = true,
        observeHandcraft = true,
        constructors = {
            startWeaponEquip = { "ISBaseTimedAction" },
        },
        followups = {
            cancelWeaponEquip = { "startWeaponEquip" },
            weaponEquipStatus = { "startWeaponEquip" },
        },
    },
    ["k0-cleaning-mixtures"] = {
        starters = { "startCleaningFluidTransfer" },
        observeReceipts = true,
    },
    ["k0-fuel-native-transfers-generator-and-delivery"] = {
        starters = { "startExpeditionFuel", "startVehicleRefuel", "startGeneratorRefuel" },
        observeReceipts = true,
    },
    ["k0-log-yard-native-stacking"] = {
        starters = { "startLogStack", "startLogUnstack" },
        observeReceipts = true,
        observeHandcraft = true,
        constructors = {
            startLogStack = { "ISHandcraftAction", "HandcraftLogic", "ItemContainer" },
            startLogUnstack = { "ISHandcraftAction", "HandcraftLogic", "ItemContainer" },
        },
    },
    ["k0-native-action-contract"] = {
        starters = { "startTrapping", "startForaging", "startTrapCraft", "startCampCraft", "startRecipeReading" },
        observeReceipts = true,
        observeHandcraft = true,
        constructors = {
            startCampCraft = { "ISHandcraftAction", "HandcraftLogic" },
            startRecipeReading = { "ISReadABook" },
            startTrapCraft = { "ISHandcraftAction", "HandcraftLogic" },
        },
    },
    ["k0-native-drink-action"] = {
        starters = { "startHabitDrink" },
        observeReceipts = true,
        observeHandcraft = true,
        constructors = {
            startHabitDrink = { "ISDrinkFluidAction", "ISHandcraftAction", "HandcraftLogic" },
        },
        followups = {
            cancelHabitDrink = { "startHabitDrink" },
            habitDrinkStatus = { "startHabitDrink" },
        },
    },
    ["k0-native-review-gaps"] = {
        starters = { "startGeneratorService", "startVehicleAreaApproach", "startCleaningFluidTransfer" },
        observeReceipts = true,
    },
    ["k0-native-smoking-action"] = {
        starters = { "startSmoke" },
        observeReceipts = true,
        observeHandcraft = true,
        constructors = {
            startSmoke = { "ISEatFoodAction", "ISHandcraftAction", "HandcraftLogic" },
        },
        followups = {
            cancelSmoke = { "startSmoke" },
            smokeStatus = { "startSmoke" },
        },
    },
}

SC_TEST_K0_CASE = assert(cases[SC_TEST_GROUP], "unknown native starter trace group")
