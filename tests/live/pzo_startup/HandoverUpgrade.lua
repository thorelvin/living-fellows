-- SPDX-License-Identifier: MIT
-- Standalone only. Use separate disposable saves for stage and each cold mode.
local SC = LivingFellows
local progress = {phase = "menu", checks = 0}
local recoveryMessage = "Handover recovery could not finish. The saved transfer has been kept."
local seenConversions = {}
local observedFailures = {}
local attempts = 0

local function read(name)
    local reader
    if type(getModStorage) == "function" then
        reader = getModStorage():reader(name)
    else
        reader = getFileReader(name, false)
    end
    if not reader then return nil end
    local value = reader:readLine()
    reader:close()
    return value
end

local function write(name, value)
    local writer
    if type(getModStorage) == "function" then
        writer = assert(getModStorage():writer(name))
    else
        writer = assert(getFileWriter(name, true, false))
    end
    writer:write(value)
    writer:close()
end

local function check(value, reason)
    progress.checks = progress.checks + 1
    assert(value, reason)
end

local function finish(ok, reason)
    if progress.done then return end
    progress.done = true
    write("handover-upgrade-result.txt",
        "result=" .. (ok and "PASS" or "FAIL") .. "\nrelease=" .. SC.Identity.release
        .. "\nworld_version=" .. tostring(IsoWorld.getWorldVersion())
        .. "\nmode=" .. tostring(progress.mode) .. "\nphase=" .. progress.phase
        .. "\nchecks=" .. progress.checks .. "\nreason=" .. tostring(reason)
        .. "\ncontinue_attempts=" .. attempts .. "\n")
end

local function phase(name)
    progress.phase = name
    progress.at = getTimestampMs()
    write("handover-upgrade-progress.txt", name .. "\n")
end

local function sample()
    return ModData.getOrCreate("LF_HandoverUpgradeProbe")
end

local function nearbySquare(player)
    local origin = assert(player:getSquare())
    for radius = 1, 8 do
        for dx = -radius, radius do
            for dy = -radius, radius do
                local square = getCell():getGridSquare(origin:getX() + dx, origin:getY() + dy, origin:getZ())
                if square and SC.GameplayUtil.isClearActorSpawnSquare(square) and square:isFree(false) then
                    return square
                end
            end
        end
    end
end

local function click(button)
    check(button and button.enable ~= false, "the actual action button should be enabled")
    button.onclick(button.target, button)
end

local function continueSave()
    check(MainScreen.LFHandoverResumeWrapped, "production Handover Continue hook was not installed")
    local world = assert(read("handover-upgrade-world.txt"), "missing disposable world name")
    attempts = attempts + 1
    MainScreen.continueLatestSave("Sandbox", world)
end

local function observeRecoveryDialog()
    local addToUIManager = ISModalDialog.addToUIManager
    ISModalDialog.addToUIManager = function(dialog, ...)
        local result = addToUIManager(dialog, ...)
        if type(dialog.text) == "string" and dialog.text:find(recoveryMessage, 1, true) then
            observedFailures[#observedFailures + 1] = dialog
        end
        return result
    end
end

local function uniqueProof(container, id)
    local count, exact = 0, false
    local items = container:getItems()
    for index = 0, items:size() - 1 do
        local item = items:get(index)
        if item:getModData().LF_HandoverUpgradeProof == true then
            count = count + 1
            exact = exact or tostring(item:getID()) == id
        end
    end
    return count == 1 and exact
end

local function blocked()
    local modal = observedFailures[attempts]
    if not modal then
        assert(getTimestampMs() - progress.at < 15000, "no recovery dialog after actual Continue")
        return
    end
    local token = assert(read("handover-upgrade-token.txt"))
    check(not SCBridge.handoverPlayerSaved(token), "blocked Continue unexpectedly committed SQL player")
    check(getSpecificPlayer(0) == nil, "blocked Continue unexpectedly admitted a player")
    write("handover-upgrade-observed-modal.txt", modal.text .. "\n")
    if attempts == 1 then
        check(modal.ok ~= nil, "the actual recovery modal should offer an OK button")
        modal:onClick(modal.ok)
        phase("menu")
        continueSave()
        return
    end
    finish(true, "both actual Continue attempts showed the retained-transfer dialog before player admission")
end

local function actOnConversion(modal)
    local token = assert(read("handover-upgrade-token.txt"))
    check(IsoWorld.getWorldVersion() == 253, "upgrade control is on the exact RC1 world version")
    check(SCBridge.handoverPlayerSaved(token) == false, "opening the stock conversion dialog wrote the player")
    check(getSpecificPlayer(0) == nil, "the player was admitted before stock conversion consent")
    progress.confirmed = progress.mode == "recovered"
    local button = progress.confirmed and modal.yes or modal.no
    check(button ~= nil, "the actual stock conversion choice is unavailable")
    modal:onClick(button)
    if progress.confirmed then
        check(SCBridge.handoverPlayerSaved(token) == true, "stock Yes did not durably commit the original successor")
        write("handover-upgrade-conversion.txt", "stock=YES\npre_title_token=false\ncommitted_token=true\n")
    else
        check(SCBridge.handoverPlayerSaved(token) == false, "declining stock conversion wrote the player")
        write("handover-upgrade-conversion.txt", "stock=NO\npre_title_token=false\ncommitted_token=false\n")
        phase("declined")
    end
end

local function selectedSuccessor(window, id)
    for index, item in ipairs(window.list.items) do
        if item.item.id == id then
            window.list.selected = index
            return true
        end
    end
    return false
end

local function stage(age)
    if progress.phase == "started" and age > 12000 then
        check(SC.Identity.release == "0.27.125" and IsoWorld.getWorldVersion() == 251,
            "preparation requires published LF 0.27.125 on Stable 251")
        check(progress.original and not progress.original:isDead(), "source primary needs to start alive")
        local original = progress.original
        check(SC.BaseLife.create(original:getSquare(), "Handover Upgrade Camp"), "fixture camp was not marked")
        progress.ticket = assert(SC.Actor.beginSpawn(assert(nearbySquare(original)), {
            recruited = true,
            identity = {forename = "Mara", surname = "Upgrade", gender = "woman", outfit = "Generic01"},
        }))
        phase("spawn")
    elseif progress.phase == "spawn" then
        local actor, why = SC.Actor.pollSpawn(progress.ticket)
        if not actor then
            check(why == "spawn_pending" and age < 15000, why)
            return
        end
        local item = assert(instanceItem("Base.Bandage"))
        item:getModData().LF_HandoverUpgradeProof = true
        actor:getInventory():AddItem(item)
        actor:getBodyDamage():getBodyPart(BodyPartType.Hand_L):setCutTime(17)
        actor:setPerkLevelDebug(Perks.Doctor, 3)
        actor:getXp():setXPToLevel(Perks.Doctor, 3)
        actor:getXp():AddXP(Perks.Doctor, .375, true, false, false, false)
        local proof = sample()
        proof.id = assert(SC.Registry.idOf(actor))
        proof.item = tostring(item:getID())
        proof.xp = actor:getXp():getXP(Perks.Doctor)
        progress.original:getBodyDamage():ReduceGeneralHealth(101)
        progress.original:setHealth(0)
        phase("death")
    elseif progress.phase == "death" then
        if not SC.Handover.isChoosing() then
            check(age < 15000, "normal death event did not enter the chooser")
            return
        end
        if age < 1800 then return end
        local window = assert(SC.HandoverUI.open())
        check(selectedSuccessor(window, sample().id), "fixture recruit absent from the production chooser")
        click(window.takeButton)
        local receipt = assert(SC.Handover.pendingReceipt())
        check(receipt.phase == "committing" and type(receipt.snapshot) == "string"
            and receipt.snapshot:match("^251:"), "pending native admission did not carry a 251 snapshot")
        sample().token = receipt.token
        -- Keep the exact native crash boundary: the source is retired and its
        -- completed snapshot is durable, but promote polling has not run.
        SC.Handover.pulse = function() end
        check(not SCBridge.handoverPlayerSaved(receipt.token), "successor SQL row already exists at interrupter")
        SCSplitScreenProbe.flushGlobalModDataForWorldExit()
        write("handover-upgrade-token.txt", receipt.token .. "\n")
        finish(true, "durable committing 251 journal before native player-row admission")
    end
end

local function verifyRecovery()
    if progress.mode == "recovered" then
        check(progress.confirmed == true, "cross-version recovery must have gone through stock Yes")
    end
    local proof = sample()
    local player = assert(getSpecificPlayer(0))
    check(proof.token and player:getModData().LF_HandoverToken == proof.token, "different successor token")
    check(SCBridge.handoverPlayerSaved(proof.token), "exact alive SQL successor is missing")
    check(player:getDescriptor():getForename() == "Mara", "successor identity changed")
    check(uniqueProof(player:getInventory(), proof.item), "exact carried item ID missing or duplicated")
    check(player:getBodyDamage():getBodyPart(BodyPartType.Hand_L):getCutTime() > 0, "successor's injury lost")
    check(player:getPerkLevel(Perks.Doctor) == 3
        and math.abs(player:getXp():getXP(Perks.Doctor) - proof.xp) < .001, "fractional native XP changed")
    check(SC.Handover.pendingReceipt() == nil and SC.Handover.retired(proof.id)
        and SC.Registry.byId(proof.id) == nil and not SC.Persistence.isPending(proof.id),
        "ownership did not settle to the player alone")
    local camp = SC.BaseLife.active()
    check(camp and camp.name == "Handover Upgrade Camp", "camp continuity lost")
    check(SC.Persistence.save(player) == true, "recovered world could not be saved")
    check(SCBridge.requestHandoverPlayerSave(), "stock player database did not accept a fresh save")
    save(false)
    phase("settle-save")
end

Events.OnMainMenuEnter.Add(function()
    if progress.mode then return end
    progress.mode = read("handover-upgrade-mode.txt")
    if progress.mode == "blocked" then observeRecoveryDialog() end
    phase("menu")
end)

Events.OnGameStart.Add(function()
    if progress.mode == "blocked" or progress.mode == "declined" then
        finish(false, "refused upgrade reached OnGameStart")
        return
    end
    SC.Scheduler.unregister("decision")
    progress.original = getSpecificPlayer(0)
    phase("started")
end)

Events.OnRenderTick.Add(function()
    if progress.done or not progress.mode then return end
    local ok, why = pcall(function()
        local age = getTimestampMs() - progress.at
        if progress.phase == "menu" then
            if attempts == 0 then
                if MainScreen.LFHandoverResumeWrapped then
                    continueSave()
                else
                    assert(age < 15000, "production Continue hook unavailable")
                end
            end
            local modal = MainScreen.instance.checkSavefileModal
            if progress.mode ~= "blocked" and modal and modal.yes and not seenConversions[modal] then
                seenConversions[modal] = true
                if progress.mode == "recovered" or progress.mode == "declined" then
                    actOnConversion(modal)
                else
                    modal:onClick(modal.yes)
                end
            end
            if progress.mode == "blocked" then blocked() end
        elseif progress.phase == "declined" then
            check(getSpecificPlayer(0) == nil and MainScreen.instance.checkSavefileModal == nil,
                "stock conversion decline must stay in the menu")
            finish(true, "stock No kept the Stable journal and player database awaiting a later Continue")
        elseif progress.mode == "stage" then
            stage(age)
        elseif progress.phase == "started" and age > 12000 then
            verifyRecovery()
        elseif progress.phase == "settle-save" and age > 3000 then
            finish(true, "actual Continue recovered exact native player state and performed a new save")
        end
    end)
    if not ok then finish(false, why) end
end)
