-- SPDX-License-Identifier: MIT
-- Runs the shipped examples on disposable clones with their player-facing
-- menus. The probe reads LF state to corroborate what the UI shows.
require "SCApiBenchProbe"
require "SCQuestLogProbe"

local Probe = {}
local Bench = SCRealSandboxHarnessProbes.SCApiBenchProbe
local Notebook = SCRealSandboxHarnessProbes.SCQuestLogProbe
local COURIER, NURSE = "example.courier", "example.last-nurse"
local FRIENDS = "example.old-friends:"
local PROOF = "LF_ExamplesProbe"
local JACK_MENU, SARAH_MENU = "Ask Jack about the delivery", "Speak with Sarah"
local BANDAGE = "Here's a bandage. I'll take the pen."
local SUPPLIES = "Give Beverly two bandages"
local HOMES = {
    roy = { x = 11143, y = 6863, z = 0,
        line = "Roy Mattingly. You haven't run into a carpenter named Lowell, have you? Down in Muldraugh?" },
    lowell = { x = 11019, y = 9421, z = 0,
        line = "Lowell Embry. I built half the porches on this road. Mind the second step." },
    beverly = { x = 8140, y = 11735, z = 0,
        line = "Kirby, Rosewood Fire. The crew's gone, but the door still locks." },
}
local THANKS = "That's the first good thing to come through that door in a while. All right. I'd ride with you."

local function shot(name) getCore():TakeFullScreenshot("lf-examples-" .. name .. ".png") end
local function entry(SC) return SC.Quests.get(COURIER, "delivery") end

local function person(SC, key)
    local owner = key == "jack" and COURIER or NURSE
    local id = SC.People.find(owner, key)
    return id and SC.Registry.byId(id)
end

local function countPeople(SC, owner, key)
    local live, requests = 0, 0
    for _, record in ipairs(SC.Registry.records()) do
        if record.source == owner and record.key == key and record.actor
            and not SC.GameplayUtil.isDead(record.actor) then live = live + 1 end
    end
    local ledger = SC.People.export()
    for _, request in pairs(ledger and ledger.requests or {}) do
        if request.owner == owner and request.key == owner .. ":" .. key then requests = requests + 1 end
    end
    return live, requests
end

local function teleport(player, x, y, z)
    player:teleportTo(x + .5, y + .5, z)
end

-- A square 7 to 10 metres off that can be walked to, so a walk back is a real one.
local function walkAway(SC, at)
    local from = getCell():getGridSquare(at.x, at.y, at.z)
    for step = 7, 10 do
        for _, direction in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
            local square = getCell():getGridSquare(at.x + direction[1] * step, at.y + direction[2] * step, at.z)
            if from and square and square:isFree(false) and square:TreatAsSolidFloor() then
                local path = SC.Navigation.findPath(from, square, { nodeBudget = 192, reachabilityOnly = true })
                if type(path) == "table" and #path > 1 then return square end
            end
        end
    end
end

local function approach(SC, player, actor)
    local U = SC.GameplayUtil
    if U.sameFloor(player, actor) and (U.distance(player, actor) or math.huge) <= 5
        and U.canSee(player, actor:getCurrentSquare()) then return true end
    local x, y, z = math.floor(actor:getX()), math.floor(actor:getY()), math.floor(actor:getZ())
    local spot = Bench.besideOnClearLine(x, y, z)
    if not spot then
        -- In a narrow kitchen only the next square may be free.
        local here = actor:getCurrentSquare()
        for _, offset in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
            local square = getCell():getGridSquare(x + offset[1], y + offset[2], z)
            if not spot and here and square and square:isFree(true) and square:TreatAsSolidFloor()
                and not here:isBlockedTo(square) then spot = { x = x + offset[1], y = y + offset[2], z = z } end
        end
    end
    if not spot then return false end
    teleport(player, spot.x, spot.y, spot.z)
    return false
end

local function menuEnabled(SC, actor, name)
    local option, menu = Bench.personMenu(SC, actor, name)
    menu:setVisible(false)
    return option ~= nil and option.notAvailable ~= true and option.onSelect ~= nil
end

local function window(SC, key, node)
    local view = SC.AddonDialogue.current()
    local ui = SC.AddonDialogueUI.window()
    local record = person(SC, key)
    if record and view and view.id == record.id and view.node == node and ui and ui:isReallyVisible() then return view end
end

local function hasChoice(view, label)
    for _, choice in ipairs(view.choices) do
        if choice.label == label then return true end
    end
    return false
end

local function quietWorld(SC)
    local sandbox = type(SandboxVars) == "table" and SandboxVars.LivingFellows
    local options = { EncountersEnabled = "productionEncounterEnabled", FirstMeetingEnabled = "firstMeetingEnabled",
        HouseholdSpawnsEnabled = "factionEnabled", BanditCampsEnabled = "banditFactionEnabled" }
    for option, setting in pairs(options) do
        if sandbox then sandbox[option] = false end
        SC.Config._setForTests(setting, false)
    end
    if sandbox then sandbox.OddballsEnabled = true end
    SC.Config._setForTests("oddballsEnabled", true)
    local pulse = SC.Oddballs.pulse
    SC.Oddballs.pulse = function() return true, "examples_probe_quiet", false end
    return function() SC.Oddballs.pulse = pulse end
end

local function folk(SC, key)
    local found, count = nil, 0
    for _, group in ipairs(SC.Factions.list(false)) do
        if group.oddball and group.oddball.id == FRIENDS .. key then
            found, count = group, count + 1
        end
    end
    return found, count, found and SC.OddballKit.livingActor(found)
end

local function build(SC, s, player, mode)
    local steps = {}
    local function add(name, action) steps[#steps + 1] = { name = name, action = action } end
    add("addons_active", function()
        local active = {}
        for _, record in ipairs(SC.ApiHost.ordered()) do active[record.id] = SC.ApiHost.isActive(record) end
        for _, id in ipairs({ COURIER, NURSE, "example.old-friends" }) do
            if not active[id] then return nil, "waiting for " .. id end
        end
        return true, "all three shipped add-ons are active"
    end)
    local function open(key, label, name)
        add(name, function()
            local record = person(SC, key)
            if not record or not record.actor or not approach(SC, player, record.actor) then return end
            local clicked, why = Bench.clickMenu(SC, record.actor, label)
            if not clicked then return nil, why end
            s.asked, s.askedAgain = { key = key, label = label }, 0
            return true, label
        end)
    end
    -- They walk over first, and the conversation ends if they can't get here.
    -- The player asks again, and the log says why it ended.
    local function askAgain(key, age)
        local asked = s.asked
        if not asked or asked.key ~= key or SC.AddonDialogue.isOpen() or age < (s.askedAgain + 1) * 3000 then return end
        local record = person(SC, key)
        if not record or not record.actor or not approach(SC, player, record.actor) then return end
        s.askedAgain = s.askedAgain + 1
        print("SC_EXAMPLES|" .. mode .. "|asked_again|" .. key .. " time " .. s.askedAgain
            .. ", the last one ended: " .. tostring(s.dialogueClosed))
        Bench.clickMenu(SC, record.actor, asked.label)
    end
    local function pick(name, key, node, label, capture, reply)
        add(name, function(age)
            local view = window(SC, key, node)
            if not view then return askAgain(key, age) end
            if age < 450 then return end
            s.asked = nil
            if reply and view.text[1] ~= reply then return false, "unexpected reply: " .. tostring(view.text[1]) end
            if capture then shot(capture) end
            if not Bench.clickButton(label) then return false, "missing visible button " .. label end
            return true, label
        end)
    end
    local function invite(key, accepted, name)
        add(name, function()
            local record = person(SC, key)
            if not record or not record.actor or not approach(SC, player, record.actor) then return end
            -- The same command as Talk's Invite to join button.
            local ok, why = SC.Commands.issue(record.id, "recruit", nil, player)
            if accepted then return ok == true and why == "recruited", tostring(why) end
            return ok == false and why == "help_unavailable", tostring(why)
        end)
    end
    local function joined(key)
        add(key .. "_joined", function()
            local record = person(SC, key)
            if record and record.recruited == true then return true, record.id end
        end)
    end
    local function notebook(state)
        add("notebook_open_" .. state, function()
            local root = SC.UI.open("status")
            if not root then return end
            return Notebook.click(root, Notebook.find(root.tabButtons, "scTab", "more")), "More tab"
        end)
        add("notebook_page_" .. state, function()
            local root = SC.UI.instance
            if not Notebook.buttonAt(root, "scMoreTab", "notebook") then return end
            return root.selectedTab == "notebook", "Notebook button"
        end)
        add("notebook_" .. state, function(age)
            if age < 450 then return end
            local note = entry(SC)
            local root = SC.UI.instance
            local controls = root.detail.content.childrenInOrder
            if not note or note.state ~= state then return nil, "entry state " .. tostring(note and note.state) end
            local text = SC.UI.text
            if state == "open" then
                local expected = { "Find a bandage for Jack", "Check the meeting place", "Leave a note for his brother" }
                if #note.steps ~= 3 or not Notebook.find(controls, "name", "The delivery") then
                    return false, "delivery title and three steps must be visible"
                end
                for index, line in ipairs(expected) do
                    if note.steps[index].done or not Notebook.find(controls, "name", text("UI_SC_Notebook_Step", line)) then
                        return false, "step " .. index .. " is not shown open"
                    end
                end
            else
                local marker = text(state == "done" and "UI_SC_Notebook_Done" or "UI_SC_Notebook_Failed", "The delivery")
                local section, shown
                for _, control in ipairs(controls) do
                    if control.name == text("UI_SC_Notebook_Ended")
                        or control.tooltip == text("UI_SC_Notebook_Ended") then section = true end
                    if section and (control.name == marker or (control.tooltip and
                            tostring(control.tooltip):find(marker, 1, true))) then shown = true end
                end
                -- The open page follows a change within a moment.
                if not shown then return nil, "Behind you is missing " .. marker end
                if state == "done" and not (note.steps[1].done and note.steps[2].done and note.steps[3].done) then
                    return false, "the finished entry must have all three steps ticked"
                end
            end
            shot("notebook-" .. state)
            if state ~= "open" then SC.UI.close() end
            return true, "delivery entry shown as " .. state
        end)
    end
    local function save(name)
        add(name, function()
            local ok, why = SC.Runtime.save()
            return ok == true, tostring(why or "LF world saved")
        end)
    end

    if mode ~= "friends" then
        for _, definition in ipairs({ { "jack", COURIER, "Wexler" }, { "sarah", NURSE, "Miller" } }) do
            local key, owner, surname = definition[1], definition[2], definition[3]
            add(key .. "_one_" .. mode, function()
                local record = person(SC, key)
                if not record or not record.actor then return end
                local live, requests = countPeople(SC, owner, key)
                local proof = ModData.get(PROOF)
                if mode ~= "stage" and not proof then return false, "requires the retained stage clone" end
                local expected = mode == "stage" or proof[key] == record.id
                local ledger = SC.People.export()
                local arrival
                for _, request in pairs(ledger.requests) do
                    if request.owner == owner and request.key == owner .. ":" .. key and request.how == "walk_in"
                        and request.state == "spawned" and request.id == record.id then arrival = request.at end
                end
                if not arrival then return nil, "walk-in request has not settled" end
                if mode == "stage" and SC.GameplayUtil.distance(record.actor, arrival) > 5 then
                    return nil, "stranger is still walking in"
                end
                return live == 1 and requests == 1 and expected and record.recruited == false
                    and SC.GameplayUtil.nameOf(record.actor):find(surname, 1, true) ~= nil,
                    "living=" .. live .. " walk-in requests=" .. requests .. " id=" .. record.id
            end)
        end
    end

    if mode == "stage" then
        invite("jack", false, "jack_invite_refused_before_promise")
        invite("sarah", false, "sarah_invite_refused_before_promise")
        open("jack", JACK_MENU, "jack_opens")
        pick("jack_maybe_later", "jack", "talk", "Maybe later.", "jack-opening")
        add("jack_no_entry_after_maybe_later", function()
            return not SC.AddonDialogue.current() and entry(SC) == nil, "window closed, Notebook unchanged"
        end)
        open("jack", JACK_MENU, "jack_opens_again")
        pick("jack_promises", "jack", "talk", "I'll help you look.", "jack-promise-choice")
        pick("jack_all_right", "jack", "promise", "All right.", "jack-promise-reply")
        notebook("open")
        add("notebook_map_button", function()
            return Notebook.buttonAt(SC.UI.instance, "scNotebookAction", "map"), "click the delivery's map button"
        end)
        add("notebook_map_pin", function(age)
            local map, note = ISWorldMap_instance, entry(SC)
            if age < 450 or not map or not map:isReallyVisible() then return end
            local at, api = note.at, map.mapAPI
            local correct = at and math.abs(api:getCenterWorldX() - at.x - .5) < .1
                and math.abs(api:getCenterWorldY() - at.y - .5) < .1
            shot("notebook-map")
            map:close()
            SC.UI.close()
            return correct == true, "world map centered on Jack's meeting place"
        end)
        open("sarah", SARAH_MENU, "sarah_opens")
        pick("sarah_refuses", "sarah", "question", "I can't make that promise.", "sarah-question")
        pick("sarah_refusal_goodbye", "sarah", "reply2", "Goodbye.", "sarah-refusal",
            "I understand. Come back if you change your mind.")
        invite("sarah", false, "sarah_invite_still_refused")
        open("sarah", SARAH_MENU, "sarah_opens_again")
        pick("sarah_promises", "sarah", "question", "I promise.", "sarah-promise-choice")
        pick("sarah_promise_goodbye", "sarah", "reply1", "Goodbye.", "sarah-promise",
            "Then I'm coming with you. Ask me along when you're ready.")
        add("stage_clone_proof", function()
            ModData.add(PROOF, { jack = person(SC, "jack").id, sarah = person(SC, "sarah").id })
            return true, "both stranger IDs recorded"
        end)
        save("stage_saved")
    elseif mode == "resume" then
        invite("jack", true, "jack_invite_accepted_after_reload")
        joined("jack")
        invite("sarah", true, "sarah_invite_accepted_after_reload")
        joined("sarah")
        add("sarah_doctor_five", function()
            return SC.GameplayUtil.perkLevel(person(SC, "sarah").actor, "Doctor") == 5, "Doctor 5"
        end)
        open("jack", JACK_MENU, "jack_opens_without_bandage")
        add("jack_no_bandage_choice", function(age)
            local view = window(SC, "jack", "talk")
            if not view then return askAgain("jack", age) end
            if age < 450 then return end
            shot("jack-without-bandage")
            return not hasChoice(view, BANDAGE) and player:getInventory():getItemCountRecurse("Base.Bandage") == 0,
                "the bandage line is absent"
        end)
        pick("jack_closes_without_bandage", "jack", "talk", "Maybe later.")
        add("jack_trade_ready", function()
            local jack = person(SC, "jack")
            local snapshot = SC.ApiHost.views.readCompanion(jack.id, true)
            if not snapshot or not snapshot.relationship then return end
            local at = entry(SC).at
            if not s.ledAway then
                local away = walkAway(SC, at)
                if not away then return false, "no walkable square 7 to 10 m from the saved meeting place" end
                teleport(player, away:getX(), away:getY(), away:getZ())
                s.ledAway = true
                return
            end
            -- He follows on his own feet before the route is asked for.
            if SC.GameplayUtil.distance(jack.actor, { x = at.x + .5, y = at.y + .5, z = at.z }) < 4 then
                return nil, "Jack hasn't followed the player away yet"
            end
            local inv, theirs = player:getInventory(), jack.actor:getInventory()
            s.relationship = snapshot.relationship
            s.playerPens, s.jackPens = inv:getItemCount("Base.Pen"), theirs:getItemCount("Base.Pen")
            s.jackBandages = theirs:getItemCount("Base.Bandage")
            return inv:AddItem("Base.Bandage") ~= nil, "set out one loose bandage and measure both inventories"
        end)
        open("jack", JACK_MENU, "jack_opens_with_bandage")
        pick("jack_hands_over_bandage", "jack", "talk", BANDAGE, "jack-bandage-choice")
        add("jack_trade_items", function(age)
            if not window(SC, "jack", "thanks") then
                -- Refused, for one while the danger check around them still
                -- runs: the window says so and the player clicks again.
                local view = window(SC, "jack", "talk")
                if age > 30000 then return false, "still refused: " .. tostring(s.exchangeRefused) end
                if view and view.refused and age - (s.clickedAgainAt or 0) >= 2000 then
                    if not s.clickedAgainAt then shot("jack-refused") end
                    s.clickedAgainAt = age
                    print("SC_EXAMPLES|resume|jack_trade_refused|" .. tostring(s.exchangeRefused))
                    Bench.clickButton(BANDAGE)
                end
                return
            end
            local inv, theirs = player:getInventory(), person(SC, "jack").actor:getInventory()
            return inv:getItemCount("Base.Pen") == s.playerPens + 1 and inv:getItemCount("Base.Bandage") == 0
                and theirs:getItemCount("Base.Pen") == s.jackPens - 1
                and theirs:getItemCount("Base.Bandage") == s.jackBandages + 1
                and entry(SC).steps[1].done, "one bandage for one pen and the first step ticked"
        end)
        add("jack_trade_relationship", function()
            local measured = SC.ApiHost.views.readCompanion(person(SC, "jack").id, true).relationship
            return measured.trust > s.relationship.trust and measured.bond > s.relationship.bond,
                "trust and bond increased"
        end)
        add("jack_walk_starts", function(age)
            if age < 450 or not window(SC, "jack", "thanks") then return end
            local actor, at = person(SC, "jack").actor, entry(SC).at
            s.walkFrom = SC.GameplayUtil.distance(actor, { x = at.x + .5, y = at.y + .5, z = at.z })
            shot("jack-thanks")
            return Bench.clickButton("Let's check the meeting place."), "clicked the route choice"
        end)
        add("jack_walk_arrives", function()
            local actor, note = person(SC, "jack").actor, entry(SC)
            if not note.steps[2].done then return end
            local at = note.at
            local distance = SC.GameplayUtil.distance(actor, { x = at.x + .5, y = at.y + .5, z = at.z })
            return s.walkFrom > 3 and distance <= 1.5 and actor:getZ() == at.z,
                string.format("Jack closed the distance from %.2f to %.2f metres", s.walkFrom, distance)
        end)
        open("jack", JACK_MENU, "jack_opens_after_walk")
        pick("jack_asks_what_he_found", "jack", "talk", "What did you find?", "jack-found-choice")
        pick("jack_leaves_note", "jack", "letter", "I'll write it. We'll leave it here.", "jack-ending")
        notebook("done")
        save("resume_saved")
    elseif mode == "lost" then
        invite("jack", true, "lost_jack_invite_accepted")
        joined("jack")
        add("lost_kill_jack", function()
            local actor = person(SC, "jack").actor
            if not pcall(function() actor:Kill(nil) end) then actor:setHealth(0) end
            return true, "killed the recruited Jack in the clone"
        end)
        add("lost_jack_died", function()
            local id, fate = SC.People.find(COURIER, "jack")
            if not id and fate == "died" then return true, fate end
        end)
        notebook("failed")
        add("lost_ready_again", function()
            SC.Lifecycle.notify("game.ready", {})
            return true, "published the same event as a world load"
        end)
        add("lost_no_second_jack", function(age)
            if age < 15000 then return end
            local live, requests = countPeople(SC, COURIER, "jack")
            local id, fate = SC.People.find(COURIER, "jack")
            return live == 0 and requests == 1 and not id and fate == "died" and entry(SC).state == "failed",
                "living=" .. live .. " requests=" .. requests .. " fate=" .. tostring(fate)
        end)
        add("lost_sarah_unchanged", function()
            local record = person(SC, "sarah")
            local live, requests = countPeople(SC, NURSE, "sarah")
            return record and record.id == ModData.get(PROOF).sarah and record.recruited == false and live == 1
                and requests == 1 and SC.PeopleStrangers.canRecruit(record) == true,
                "same Sarah, still a stranger with the promise in place"
        end)
    else
        local function visit(key, suffix)
            suffix = suffix or ""
            local home = HOMES[key]
            add(key .. "_approach" .. suffix, function()
                s.outdoor = false
                teleport(player, home.x - 32, home.y, home.z)
                return true, "load the home from outside"
            end)
            add(key .. "_appears_once" .. suffix, function(age)
                if age < 2000 then return end
                if not s.outdoor then
                    local square = player:getCurrentSquare()
                    if not square or not square:TreatAsSolidFloor() or square:getBuilding()
                        or not square:isFree(false) then
                        for dx = 0, 6 do
                            for dy = -6, 6 do
                                local candidate = getCell():getGridSquare(home.x - 32 - dx, home.y + dy, home.z)
                                if candidate and candidate:isFree(false) and candidate:TreatAsSolidFloor()
                                    and not candidate:getBuilding() then
                                    teleport(player, candidate:getX(), candidate:getY(), home.z)
                                    s.outdoor = true
                                    return
                                end
                            end
                        end
                        return nil, "waiting for a loaded outdoor approach square"
                    end
                    s.outdoor = true
                end
                local group, count, actor = folk(SC, key)
                if not actor then return nil, "placed Folk waiting: " .. tostring(SC.PlacedSites.waitingReason(FRIENDS .. key)) end
                return count == 1 and (not s.folkIds[key] or s.folkIds[key] == group.id), group.id
            end)
            add(key .. "_near" .. suffix, function()
                local group, _, actor = folk(SC, key)
                if not actor or not approach(SC, player, actor) then return end
                s.folkIds[key] = group.id
                return true, "player has a clear view of the Folk"
            end)
            if suffix == "" then
                add(key .. "_greets", function(age)
                    if age < 450 or not s.lines[key] then return end
                    shot(key)
                    return s.lines[key] == home.line and s.appearances[key] == 1 and s.unseen[key] == true,
                        s.lines[key]
                end)
            end
        end
        local function recruitable(key, expected, name)
            add(name, function()
                local _, _, actor = folk(SC, key)
                if not actor then return end
                local label = SC.UI.text("UI_SC_Faction_RecruitmentAsk")
                return menuEnabled(SC, actor, label) == expected, "ask about a trial is " .. tostring(expected)
            end)
        end

        visit("roy")
        recruitable("roy", false, "roy_closed_before_lowell")
        visit("lowell")
        recruitable("lowell", true, "lowell_recruitable")
        visit("beverly")
        recruitable("beverly", false, "beverly_closed_before_delivery")
        add("beverly_no_bandages", function()
            local _, _, actor = folk(SC, "beverly")
            return not menuEnabled(SC, actor, SUPPLIES) and player:getInventory():getItemCountRecurse("Base.Bandage") == 0,
                "delivery disabled without bandages"
        end)
        add("beverly_two_bandages", function()
            local inv = player:getInventory()
            local one, two = inv:AddItem("Base.Bandage"), inv:AddItem("Base.Bandage")
            local _, _, actor = folk(SC, "beverly")
            return one ~= nil and two ~= nil and menuEnabled(SC, actor, SUPPLIES), "delivery enabled with two bandages"
        end)
        add("beverly_delivery", function()
            local _, _, actor = folk(SC, "beverly")
            s.beverlyBandages = actor:getInventory():getItemCountRecurse("Base.Bandage")
            return Bench.clickMenu(SC, actor, SUPPLIES)
        end)
        add("beverly_exact_delivery", function()
            local group, _, actor = folk(SC, "beverly")
            if group.oddball.stage ~= "supplied" then return end
            return player:getInventory():getItemCountRecurse("Base.Bandage") == 0
                and actor:getInventory():getItemCountRecurse("Base.Bandage") == s.beverlyBandages + 2,
                "Beverly took exactly two bandages"
        end)
        add("beverly_thanks", function(age)
            if not s.thanks or age < 450 then return end
            shot("beverly-thanks")
            return s.thanks == THANKS, s.thanks
        end)
        recruitable("beverly", true, "beverly_recruitable_after_delivery")
        add("beverly_asks", function()
            local _, _, actor = folk(SC, "beverly")
            return Bench.clickMenu(SC, actor, SC.UI.text("UI_SC_Faction_RecruitmentAsk"))
        end)
        add("beverly_trial", function()
            local _, _, actor = folk(SC, "beverly")
            local clicked, why = Bench.clickMenu(SC, actor, SC.UI.text("UI_SC_Faction_RecruitmentStartTrial"))
            if clicked then return true, why end
            return nil, why
        end)
        add("beverly_join_decision", function()
            local group = folk(SC, "beverly")
            if not group.recruitment or group.recruitment.status ~= "trial" then return end
            -- This drives LF's decision after the player's ask and trial.
            return SC.FactionRecruitment.decide(group, player, "join")
        end)
        add("beverly_joined", function()
            local group = folk(SC, "beverly")
            local state = group.recruitment
            local record = state and state.joinedActorId and SC.Registry.byId(state.joinedActorId)
            return state and state.status == "joined" and record and record.recruited == true,
                "trial ended with Beverly permanently recruited"
        end)
        visit("roy", "_again")
        recruitable("roy", true, "roy_recruitable_after_lowell")
    end
    return steps
end

local function watch(SC, s, player)
    local say, report = SC.Oddballs.say, SC.Diagnostics.report
    local closed = SC.Lifecycle.publishDialogueClosed
    SC.Lifecycle.publishDialogueClosed = function(owner, id, name, reason)
        s.dialogueClosed = reason
        return closed(owner, id, name, reason)
    end
    -- The internal reason: the public one folds several into one.
    local exchange = SC.Trade.exchangeCompanion
    SC.Trade.exchangeCompanion = function(actor, ...)
        local okay, reason, extra = exchange(actor, ...)
        if not okay then
            local held = {}
            for _, row in ipairs(SC.Trade.companionItems(actor) or {}) do held[#held + 1] = row.type .. "=" .. row.count end
            s.exchangeRefused = tostring(reason) .. " he can give " .. table.concat(held, ",")
                .. " pens=" .. actor:getInventory():getItemCount("Base.Pen")
        end
        return okay, reason, extra
    end
    SC.Oddballs.say = function(actor, line, options)
        local ok, why = say(actor, line, options)
        local key = options and options.id and options.id:match("^example%.old%-friends:(%w+)$")
        if ok and key then
            if options.beat == "greet" then s.lines[key] = line end
            if key == "beverly" and options.beat == "thanks" then s.thanks = line end
        end
        return ok, why
    end
    SC.Diagnostics.report = function(category, id, message, detail, ...)
        local key = type(id) == "string" and id:match("^example%.old%-friends:(%w+)$")
        if key and message == "placed Folk appeared" then
            local x, y, z = tostring(detail):match("^(%-?%d+),(%-?%d+),(%-?%d+)$")
            local square = x and getCell():getGridSquare(tonumber(x), tonumber(y), tonumber(z))
            s.appearances[key] = (s.appearances[key] or 0) + 1
            s.unseen[key] = square ~= nil and not SC.GameplayUtil.canSee(player, square)
        end
        return report(category, id, message, detail, ...)
    end
    return function()
        SC.Oddballs.say, SC.Diagnostics.report = say, report
        SC.Trade.exchangeCompanion, SC.Lifecycle.publishDialogueClosed = exchange, closed
    end
end

function Probe.step(H, current, check, result, setPhase)
    local SC, player, mode = LivingFellows, H.player, H.config.examples_mode
    if not H.examplesProbe then
        local removed, load = Bench.makeRoom(player)
        local s = { index = 1, lines = {}, appearances = {}, unseen = {}, folkIds = {},
            restoreWorld = quietWorld(SC) }
        if mode == "friends" then
            SC.Config._setForTests("factionRecruitmentEnabled", true)
        end
        s.unwatch = watch(SC, s, player)
        s.steps = build(SC, s, player, mode)
        H.examplesProbe = s
        print("SC_EXAMPLES|setup|" .. mode .. "|emptied " .. removed .. " items, load " .. load)
        setPhase("examples_" .. s.steps[1].name, current)
        return
    end

    local s = H.examplesProbe
    local function finish()
        if s.unwatch then s.unwatch() end
        s.restoreWorld()
        setPhase("finish", current)
    end
    local step, age = s.steps[s.index], current - H.phaseStartedAt
    local called, passed, detail = pcall(step.action, age)
    if not called then
        result("FAIL", "examples_" .. step.name, tostring(passed))
        return finish()
    end
    if passed == nil then
        if detail then s.waitDetail = detail end
        if age >= 240000 then
            result("FAIL", "examples_" .. step.name, "waited four minutes for " .. step.name
                .. (s.waitDetail and " (" .. s.waitDetail .. ")" or ""))
            return finish()
        end
        return
    end
    check("examples_" .. step.name, passed, detail or step.name)
    print("SC_EXAMPLES|" .. mode .. "|" .. step.name .. "|" .. tostring(detail))
    if not passed then return finish() end
    s.index, s.waitDetail = s.index + 1, nil
    local nextStep = s.steps[s.index]
    if nextStep then setPhase("examples_" .. nextStep.name, current) else finish() end
end

SCRealSandboxHarnessProbes.SCExamplesProbe = Probe
return Probe
