-- SPDX-License-Identifier: MIT

local user = LivingFellows.UserOptions
local api = PZAPI.ModOptions
local group = api:getOptions("LivingFellows")

assert(group ~= nil and group:getOption("pzOptimizerCompatibility") == nil, "retired optimizer setting is hidden")
assert(user.get("terminalLamp")=="flash","movement lamp defaults to Flash")
assert(user.get("emmaMissedLog") == false, "unverified privacy choice defaults to no logging")
assert(user.get("banditsCompatibility") == true, "Bandits compatibility defaults on")
assert(user.get("alifeCompatibility") == true, "A-Life compatibility defaults on")
assert(user.get("chatter") == "normal", "chatter default before load")
assert(user.get("coughSneezes") == "normal", "cough default before load")
assert(user.get("ordinaryColds") == true, "ordinary colds default before load")
assert(user.get("protectRecruitedCompanions") == false,
    "friendly-fire protection default before load")

local loaded, reason = user.load()
assert(loaded == true, tostring(reason))
assert(#api.Data == 1, "legacy preference intake has no second Options group")
assert(user.get("chatter") == "rare", "current chatter wins over later legacy row")
assert(user.get("coughSneezes") == "rare", "saved cough setting loaded")
assert(user.get("ordinaryColds") == false, "saved cold setting loaded")
assert(user.get("banditsCompatibility") == false, "saved Bandits Off setting loaded")
assert(user.get("alifeCompatibility") == false, "current A-Life Off wins over legacy On")
assert(user.get("pzOptimizerCompatibility") == nil, "legacy optimizer preference has no effect")
assert(user.get("terminalLamp") == "steady", "legacy lamp choice migrates")
assert(user.get("speechColors") == "speaker", "invalid legacy choice preserves default")
assert(SC_TEST_STORAGE_ATTEMPTS() == 2, "option load retries temporary scoped-read failure")
assert(user.get("emmaMissedLog") == false, "old EMMA opt-out is honored on the new storage API")
assert(#SC_TEST_MOD_OPTIONS_DISK() == 13, "loading preferences leaves the original file intact")
assert(user.get("protectRecruitedCompanions") == true,
    "saved player-attack protection loaded")
assert(SCBridge.calls[#SCBridge.calls] == true, "saved protection synced to native gate")
local savedComfort = SCBridge.comfortCalls[#SCBridge.comfortCalls]
assert(savedComfort.mode == "rare" and savedComfort.ordinaryColds == false,
    "saved comfort choices reach the native constructor defaults")
assert(LivingFellows.Gestures.nativeOptionApplies == 1,
    "saved symptom preferences sent to native actors")

-- MainOptions applies widget values, then calls each options:apply() and saves.
group:getOption("chatter"):setValue(2)
group:getOption("coughSneezes"):setValue(3)
group:getOption("ordinaryColds"):setValue(true)
group:getOption("banditsCompatibility"):setValue(true)
group:getOption("alifeCompatibility"):setValue(true)
group:getOption("protectRecruitedCompanions"):setValue(false)
group:apply()
assert(user.get("chatter") == "less", "Apply updates chatter live")
assert(user.get("coughSneezes") == "off", "Apply updates coughs live")
assert(user.get("ordinaryColds") == true, "Apply updates colds live")
assert(user.get("protectRecruitedCompanions") == false,
    "Apply updates protection live")
assert(SCBridge.calls[#SCBridge.calls] == false, "Apply updates native gate live")
local liveComfort = SCBridge.comfortCalls[#SCBridge.comfortCalls]
assert(liveComfort.mode == "off" and liveComfort.ordinaryColds == true,
    "Apply updates native constructor defaults live")
assert(LivingFellows.Gestures.nativeOptionApplies == 2,
    "Apply updates existing companions immediately")

assert(user.get("speechColors") == "speaker")
group:getOption("speechColors"):setValue(2)
group:apply()
assert(user.get("speechColors") == "white", "white option applies live")
api:save()
local disk = SC_TEST_MOD_OPTIONS_DISK()
assert(disk[7] == "combobox|LivingFellows|banditCamps|1")
assert(disk[8] == "combobox|LivingFellows|speechColors|2")
assert(disk[1] == "combobox|LivingFellows|chatter|2")
assert(disk[2] == "combobox|LivingFellows|coughSneezes|3")
assert(disk[3] == "tickbox|LivingFellows|ordinaryColds|true")
assert(disk[4] == "tickbox|LivingFellows|protectRecruitedCompanions|false")
assert(disk[5] == "tickbox|LivingFellows|banditsCompatibility|true")
assert(disk[6] == "tickbox|LivingFellows|alifeCompatibility|true")
assert(disk[9] == "combobox|LivingFellows|terminalLamp|2", "Apply stores migrated settings under the current ID")
assert(disk[11] == "tickbox|LivingFellows|emmaMissedLog|false", "Apply preserves the migrated EMMA opt-out")
assert(disk[#disk] == "tickbox|AnotherMod|enabled|false", "Apply retains the unrelated row")
for _, row in ipairs(disk) do
    if row:find("|SurvivorCompanion|", 1, true) then
        assert(row == "tickbox|SurvivorCompanion|pzOptimizerCompatibility|false",
            "Apply retires migrated rows and leaves the unrecognized preference inert")
    end
end

-- Changing memory and reloading must restore the persisted values.
group:getOption("chatter"):setValue(1)
group:getOption("coughSneezes"):setValue(1)
group:getOption("ordinaryColds"):setValue(false)
group:getOption("protectRecruitedCompanions"):setValue(true)
group:apply()
assert(user.load() == true)
assert(user.get("chatter") == "less")
assert(user.get("coughSneezes") == "off")
assert(user.get("ordinaryColds") == true)
assert(user.get("protectRecruitedCompanions") == false)
assert(user.get("pzOptimizerCompatibility") == nil, "obsolete optimizer setting stays unavailable after reload")

SC_TEST_SET_MOD_OPTIONS_DISK({
    "combobox|LivingFellows|chatter|99",
    "combobox|LivingFellows|coughSneezes|0",
})
assert(user.load() == true)
assert(user.get("chatter") == "normal", "invalid chatter index uses default")
assert(user.get("coughSneezes") == "normal", "invalid cough index uses default")

assert(user.get("speechColors") == "white", "white option survives reload")
group:getOption("speechColors"):setValue(99)
group:apply()
assert(user.get("speechColors") == "speaker", "malformed colour option uses default")

MainOptions:addModOptionsPanel()
assert(MainOptions.pages == 1, "the game's page is built once")
assert(user.get("naturalBehaviour") == "full", "idle movements are on by default")
group:getOption("naturalBehaviour"):setValue(3)
group:apply()
assert(user.get("naturalBehaviour") == "off", "idle movements switch off live")
local dropdowns = 0
for _, option in ipairs(group.data) do
    if option.type == "combobox" then
        dropdowns = dropdowns + 1
        assert(option.element.tooltip and option.element.tooltip.defaultTooltip == option.tooltip
            and option.tooltip:find("_Tooltip$"), option.id .. " shows its explanation")
    elseif option.type == "tickbox" then
        assert(option.element.tooltip == option.tooltip, option.id .. " keeps the game's tooltip")
    end
end
assert(dropdowns == 6, "chatter, coughs, bandit camps, speech colours, the lamp and idle movements")

local config = LivingFellows.Config
local sandbox = { LivingFellows = { BanditCampsEnabled = true, BanditCampDailyChance = 1, MaxBanditCamps = 2 } }
local rate = group:getOption("banditCamps")
local function applyRate(index, expected)
    rate:setValue(index)
    group:apply()
    assert(user.get("banditCamps") == expected)
end
local function expectBandits(enabled, chance, cooldown)
    assert(config.get("banditFactionEnabled") == enabled)
    assert(config.get("banditFactionDailySpawnChancePercent") == chance)
    assert(config.get("banditFactionSpawnCooldownDays") == cooldown)
    assert(config.get("banditFactionMaxCamps") == 2)
    assert(config.get("banditFactionFirstEligibleDay") == config.defaults.banditFactionFirstEligibleDay)
end
assert(user.get("banditCamps") == "world")
applyRate(3, "fewer")
assert(config.refreshSandbox(sandbox))
expectBandits(true, 1, 20)
sandbox.LivingFellows.BanditCampDailyChance = 0
assert(config.refreshSandbox(sandbox))
expectBandits(true, 0, 20)
sandbox.LivingFellows.BanditCampDailyChance = 61
assert(config.refreshSandbox(sandbox))
expectBandits(true, 30, 20)
applyRate(4, "more")
expectBandits(true, 100, 5)
applyRate(2, "none")
expectBandits(false, 61, 10)
config._setForTests("banditFactionEnabled", true)
config._setForTests("banditFactionDailySpawnChancePercent", 77)
assert(config.get("banditFactionEnabled") == true and config.get("banditFactionDailySpawnChancePercent") == 77)
config._resetForTests()
applyRate(1, "world")
expectBandits(true, 61, 10)
sandbox.LivingFellows.BanditCampsEnabled = false
assert(config.refreshSandbox(sandbox))
applyRate(4, "more")
expectBandits(false, 100, 5)
api:save()
applyRate(1, "world")
assert(user.load() and user.get("banditCamps") == "more")
SC_TEST_REPORT = "SCUserOptions legacy migration, persistence and live Apply PASS"
