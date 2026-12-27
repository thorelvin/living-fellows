-- SPDX-License-Identifier: MIT
local SC, T = LivingFellows, MEDICAL_CONTEXT_TEST
local restoreNative = T.installNativeMenus()
local player = T.doctor
local function root()
    local menu = T.nativeMenu()
    T.nativeRoot = menu
    return menu
end

local function child(menu, option)
    return option.subOption and menu:getSubMenu(option.subOption)
end

local function find(menu, key)
    for _, option in ipairs(menu.options) do
        if option.scMenuKey == key or option.name == key then return option end
        local nested = child(menu, option)
        if nested then
            local found = find(nested, key)
            if found then return found end
        end
    end
end

local halo, haloCount
function player:setHaloNote(message)
    halo, haloCount = message, haloCount + 1
end

local function expect(menu, key, expected)
    local option = assert(find(menu, key), "missing option " .. key)
    halo, haloCount = nil, 0
    local accepted, reason = option.onSelect(option.target, option.param1, option.param2,
        option.param3, option.param4, option.param5, option.param6, option.param7)
    assert(halo == expected and haloCount == (expected and 1 or 0),
        key .. " expected " .. tostring(expected) .. " but showed " .. tostring(halo))
    return accepted, reason
end

local household = { id = "family", name = "Household", members = {} }
local visitor = { id = "story", name = "Folk", lifecycle = "settled",
    oddball = { stage = "payout_pending" }, members = { { actorId = T.patient.id } } }
local contract = { id = "contract", kind = "retrieve_item", revealed = true, preparation = "ready" }
local contractSummary = { offer = contract, progress = { ready = true } }
SC.GameplayUtil.distance = function(a, b) return math.abs(a:getX() - b:getX()) + math.abs(a:getY() - b:getY()) end
local opened, withdrawn
SC.Factions = {
    list = function(discovered) return discovered and { household } or { visitor } end,
    group = function(id) if id == visitor.id then return visitor end end,
    summary = function() return { social = contractSummary } end,
}
local function refused() return false, "backend_refused" end
SC.FactionContracts = {
    canTalk = function() return true end, requestAccess = refused,
    talk = refused, summary = function() return contractSummary end,
    withdraw = function(id)
        assert(id == household.id)
        withdrawn = true
        return true, "promise_withdrawn"
    end,
}
SC.FactionLife = {
    shelterOffer = function() return true end,
    replyToShelterOffer = function() return true, "internal_shelter_receipt" end,
}
SC.UI.openQuestOffer = function(id) assert(id == household.id) opened = "offer" end
SC.UI.openQuestTurnIn = function(id) assert(id == household.id) opened = "turn-in" end

local added, storyDetail
local choices = {
    { id = "car_ready", label = "Tell Joy the car is ready", enabled = true },
    { id = "join", label = "Invite Eli to join", detail = "candidate_not_loaded", detailIsReason = true },
    { id = "trial", label = "Start the trial", reason = "trial_not_ready" },
    { id = "splint", label = "Treat Eli's broken leg", detail = "Bring a splint" },
}
SC.Oddballs = {
    menuOptions = function() return choices end,
    isAdded = function() return added == true end,
    storyAction = function() return true, storyDetail end,
}

local function worldMenu()
    local menu = root()
    SC.UIContext.fillWorldObjectContextMenu(0, menu, {}, false)
    return menu
end

local storyMenu = worldMenu()
local storyRoot = assert(find(storyMenu, "strange_folk"))
local function assertNoProgress(menu)
    for _, option in ipairs(menu.options) do
        assert(not option.name:find("UI_SC_Oddball_Progress", 1, true)
            and not option.name:find("payout_pending", 1, true), "internal story progress row")
        local nested = child(menu, option)
        if nested then assertNoProgress(nested) end
    end
end
assert(storyRoot and find(storyMenu, choices[1].label))
assertNoProgress(storyMenu)
for _, key in ipairs({ "UI_SC_Evacuation_CarAccepted", "UI_SC_Evacuation_PayoutPending" }) do
    storyDetail = key
    expect(storyMenu, choices[1].label, key)
end
added = true
expect(storyMenu, choices[1].label, nil)
added = false
assert(not find(storyMenu, choices[2].label).toolTip and not find(storyMenu, choices[3].label).toolTip,
    "story choice tooltips must omit both detail codes and refusal reasons")
assert(find(storyMenu, choices[4].label).toolTip.description == choices[4].detail,
    "authored story tooltip stays")
assert(choices[2].detail == "candidate_not_loaded" and choices[3].reason == "trial_not_ready",
    "menu rendering preserves the original options")
added = true
assert(find(worldMenu(), choices[4].label).toolTip.description == choices[4].detail,
    "add-on tooltip text stays")
local originalChoices = choices
choices = {}
assert(find(worldMenu(), "UI_SC_Oddball_NoAction"), "a story with no choices keeps its explanation")
choices = originalChoices

local generic = "UI_SC_Oddball_ActionUnavailable"
local menu = worldMenu()
expect(menu, "UI_SC_Faction_AskStatus", generic)
expect(menu, "UI_SC_Faction_RequestAccess", generic)
for answer, sentence in pairs({ lower_weapon_required = "UI_SC_Faction_LowerWeapon",
    trust_too_low = "UI_SC_Faction_TrustTooLow", invitation_contested = generic }) do
    SC.FactionContracts.requestAccess = function() return false, answer end
    expect(menu, "UI_SC_Faction_RequestAccess", sentence)
end
SC.FactionContracts.requestAccess = function() return true, "guest_access_granted" end
expect(menu, "UI_SC_Faction_RequestAccess", "UI_SC_Faction_AccessGranted")
SC.FactionContracts.requestAccess = function() error("trust_too_low") end
expect(menu, "UI_SC_Faction_RequestAccess", generic)
SC.FactionContracts.talk = function() return false, "backend_refused", true end
expect(menu, "UI_SC_Faction_AskStatus", nil)
local authored = "I need more time before I make that choice."
SC.FactionContracts.talk = function() return false, "backend_refused", false, authored end
expect(menu, "UI_SC_Faction_AskStatus", authored)
SC.FactionContracts.talk = function() return true, authored, true, authored end
expect(menu, "UI_SC_Faction_AskStatus", nil)
SC.FactionContracts.talk = function() return true, authored, false, authored end
expect(menu, "UI_SC_Faction_AskStatus", authored)
SC.FactionContracts.talk = function() error("backend exception details") end
expect(menu, "UI_SC_Faction_AskStatus", generic)
expect(menu, "UI_SC_Faction_AcceptShelter", "UI_SC_Faction_ShelterAccepted")
expect(menu, "UI_SC_Faction_DeclineShelter", "UI_SC_Faction_ShelterDeclined")

contractSummary.active = nil
expect(worldMenu(), "UI_SC_Faction_AcceptContract", nil)
assert(opened == "offer", "accept opens the existing quest window")
contractSummary.offer, contractSummary.active = nil, contract
local active = worldMenu()
expect(active, "UI_SC_Faction_FulfillContract", nil)
assert(opened == "turn-in", "turn-in opens the existing quest window")
expect(active, "UI_SC_Faction_WithdrawContract", "UI_SC_Faction_WithdrawConfirm")
assert(not withdrawn, "withdraw must still wait for confirmation")
expect(active, "UI_SC_Faction_WithdrawContract", nil)
assert(withdrawn, "the second click withdraws")

local inventory, radio = {}, {}
function radio:getContainer() return inventory end
function player:getInventory() return inventory end
function player:getSecondaryHandItem() return radio end
SC.GameplayUtil.instanceOf = function(item, class) return item == radio and class == "Radio" end
SC.OddballDistressRadio = {
    replyOptions = function() return { { groupId = "rescue", label = "Reply" } } end,
    answer = refused,
}
SC.OddballSoldier = {
    radioOptions = function() return { { groupId = "hatcher", topic = "identify", label = "Identify" } } end,
    call = refused,
}
local radioMenu = root()
SC.UIContext.fillRadioContextMenu(0, radioMenu, { radio })
local distress, soldier = "radio.distress.rescue", "radio.soldier.hatcher:identify"
local okay, reason = expect(radioMenu, distress, generic)
assert(okay == false and reason == "backend_refused", "distress refusal is still returned")
okay, reason = expect(radioMenu, soldier, generic)
assert(okay == false and reason == "backend_refused", "soldier refusal is still returned")
SC.OddballDistressRadio.answer = function() return true, "location_marked" end
okay, reason = expect(radioMenu, distress, "Rescue location marked on your map.")
assert(okay == true and reason == "location_marked", "distress receipt is still returned")
SC.OddballDistressRadio.answer = function() return true, authored, nil, authored end
expect(radioMenu, distress, authored)
SC.OddballDistressRadio.answer = function() return true, "internal_radio_status" end
expect(radioMenu, distress, nil)
SC.OddballDistressRadio.answer = function() return false, "backend_refused", true end
expect(radioMenu, distress, nil)
SC.OddballDistressRadio.answer = function() return false, "backend_refused", false, authored end
expect(radioMenu, distress, authored)
SC.OddballDistressRadio.answer = function() error("backend radio exception") end
expect(radioMenu, distress, generic)
SC.OddballSoldier.call = function() return true, "hatcher_called" end
okay, reason = expect(radioMenu, soldier, nil)
assert(okay == true and reason == "hatcher_called", "soldier receipt is still returned")
SC.OddballSoldier.call = function() return false, "backend_refused", true end
expect(radioMenu, soldier, nil)
SC.OddballSoldier.call = function() return false, "backend_refused", false, authored end
expect(radioMenu, soldier, authored)
SC.OddballSoldier.call = function() error("backend radio exception") end
expect(radioMenu, soldier, generic)
restoreNative()
