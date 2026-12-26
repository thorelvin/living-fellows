-- SPDX-License-Identifier: MIT
-- Disposable clone or a new world made by the harness. API 1.4 story starts
-- (lf.scenarios, 0.27.475). A test add-on registers on the 1.4 preview as
-- the game loads and defines two stories: live.story:pair brings Nora Storey
-- (close by, with a bat and trust 30) and Emil Storey (walks in);
-- live.story:alone brings nobody. scenario_mode:
--   start     a new world: asked, waits, the pair is chosen, both come.
--   ask       a new world: asked, saved without an answer.
--   answer    the save from ask: still asked; the pair is chosen, both come.
--   chosen    the save from start or answer: the same story and people, told
--             once, nothing made again.
--   existing  an ordinary save: never asked.
-- The player stays where the game put them, with god and ghost mode.
local Probe = {}
local CONFIG_FILE = "LivingFellowsHarness/config.ini"
local PROOF = "LF_ScenarioProbeProof"
local PAIR, ALONE = "live.story:pair", "live.story:alone"

local function configured(key)
    local storage = type(getModStorage) == "function" and getModStorage() or nil
    local reader = storage and storage:reader(CONFIG_FILE)
        or type(getFileReader) == "function" and getFileReader(CONFIG_FILE, true) or nil
    if not reader then return nil end
    local found
    while true do
        local line = reader:readLine()
        if line == nil then break end
        local name, value = string.match(line, "^([%w_]+)=(.*)$")
        if name == key then found = value end
    end
    reader:close()
    return found
end

-- Registration has to happen while the game loads, before add-ons seal.
local mode = configured("scenario_mode")
local addon, registerFailure, definedPair, definedAlone
local seen = { ran = {}, started = {}, recruited = {} }
if mode and mode ~= "" then
    local SC = LivingFellows
    if SC and SC.ApiHost and SC.API and SC.ApiHost.preview("1.4") then
        local okay, value, reason = pcall(SC.API.addon,
            { id = "live.story", name = "Live story probe", version = "1", api = "1.4" })
        addon = okay and value or nil
        registerFailure = okay and reason or value
        if addon then
            definedPair = { addon.scenarios.define({
                name = "pair", label = "Live: the three of you",
                description = "Nora Storey is with you, and Emil Storey is on the way.",
                people = {
                    { key = "nora", identity = { forename = "Nora", surname = "Storey", gender = "female" },
                        kit = { "Base.BaseballBat" }, relationship = { trust = 30 } },
                    { key = "emil", how = "walk_in",
                        identity = { forename = "Emil", surname = "Storey", gender = "male" } },
                },
                run = function(context) seen.ran[#seen.ran + 1] = context.name end,
            }) }
            definedAlone = { addon.scenarios.define({ name = "alone", label = "Live: alone",
                description = "Nobody comes with you." }) }
            addon.events.on("game.ready", function()
                local name, state = addon.scenarios.current()
                seen.ready = tostring(name) .. "," .. tostring(state)
            end)
            addon.events.on("scenario.started", function(data) seen.started[#seen.started + 1] = data end)
            addon.events.on("companion.recruited", function(data) seen.recruited[#seen.recruited + 1] = data end)
        end
    else
        registerFailure = "preview_unavailable"
    end
end

local function describe(rows)
    local parts = {}
    for _, row in ipairs(rows or {}) do
        parts[#parts + 1] = tostring(row.key) .. "=" .. tostring(row.outcome) .. ":" .. tostring(row.id)
            .. ":" .. tostring(row.reason)
    end
    return table.concat(parts, " ")
end

function Probe.step(H, current, check, result, setPhase)
    local SC, player = LivingFellows, H.player
    H.scenarioState = H.scenarioState or {}
    local s = H.scenarioState
    local function finish()
        if s.ghost ~= nil then player:setGhostMode(s.ghost) end
        if s.god ~= nil then player:setGodMod(s.god) end
        setPhase("finish", current)
    end
    local function fail(what, detail)
        result("FAIL", "scenario_" .. what, tostring(detail))
        finish()
    end
    local function note(what, detail)
        print("SC_REAL_SANDBOX|NOTE|scenario_" .. what .. "|" .. tostring(detail))
    end
    local function waited(ms) return current - H.phaseStartedAt >= ms end
    local function state()
        local name, word = addon.scenarios.current()
        return tostring(name) .. "," .. tostring(word)
    end
    local function saved()
        local document = ModData.get("LF_AddonsV1")
        return type(document) == "table" and document.scenario or nil
    end
    -- Recruited companions with this name, so a second one made by mistake counts.
    local function named(forename)
        local found = {}
        for _, record in ipairs(SC.Registry.records()) do
            local descriptor = record.recruited and record.actor and record.actor:getDescriptor()
            if descriptor and descriptor:getForename() == forename and descriptor:getSurname() == "Storey" then
                found[#found + 1] = record
            end
        end
        return found
    end
    local function companions()
        local count = 0
        for _, record in ipairs(SC.Registry.records()) do if record.recruited then count = count + 1 end end
        return count
    end
    local function meters(actor) return SC.GameplayUtil.distance(actor, player) or 999 end
    local function save(what)
        local written = SC.Runtime.save()
        result(written and "PASS" or "FAIL", "scenario_" .. what .. "_saved", "saved=" .. tostring(written))
        finish()
    end

    if H.phase == "scenario_load" then
        if not s.loadAt then
            s.ghost, s.god = player:isGhostMode(), player:isGodMod()
            player:setGhostMode(true)
            player:setGodMod(true)
            s.loadAt = current
            return
        end
        if not waited(3000) then return end
        if not addon then return fail("addon", "the test add-on did not register: " .. tostring(registerFailure)) end
        check("scenario_defined", definedPair[1] == true and definedAlone[1] == true,
            tostring(definedPair[2]) .. " " .. tostring(definedPair[3]) .. " | " .. tostring(definedAlone[2]))
        local clock = getGameTime()
        note("world", "age=" .. tostring(clock:getWorldAgeHours()) .. " start=" .. tostring(clock:getStartTimeOfDay())
            .. " hour=" .. tostring(clock:getTimeOfDay()) .. " at=" .. math.floor(player:getX()) .. ","
            .. math.floor(player:getY()) .. "," .. math.floor(player:getZ()) .. " indoors="
            .. tostring(player:getCurrentSquare() and player:getCurrentSquare():getRoom() ~= nil))
        if mode == "existing" then
            check("scenario_existing_not_asked", seen.ready == "nil,not_offered" and state() == "nil,not_offered"
                    and SC.Scenarios.offer() == nil and saved() == nil,
                "at game.ready " .. tostring(seen.ready) .. " now " .. state())
            local okay, reason = SC.Scenarios.choose(PAIR)
            check("scenario_existing_refused", okay == false and reason == "scenario_not_waiting", tostring(reason))
            return finish()
        end
        if mode == "chosen" then return setPhase("scenario_chosen", current) end
        local rows = SC.Scenarios.offer() or {}
        check("scenario_asked", seen.ready == "nil,waiting" and state() == "nil,waiting" and #rows == 2
                and rows[1].id == PAIR and rows[1].people == 2 and rows[1].reason == nil and rows[2].id == ALONE,
            "at game.ready " .. tostring(seen.ready) .. " now " .. state() .. " rows=" .. #rows)
        check("scenario_waiting_saved", saved() and saved().state == "waiting", "state=" .. tostring(saved() and saved().state))
        s.companionsBefore = companions()
        return setPhase("scenario_waiting", current)
    end

    -- Unanswered, nothing happens and LF's first visitor stays away.
    if H.phase == "scenario_waiting" then
        if not waited(15000) then return end
        check("scenario_unanswered_quiet", state() == "nil,waiting" and companions() == s.companionsBefore
                and #seen.ran == 0 and #seen.started == 0 and SC.FirstMeeting.export().phase == "new",
            state() .. " companions=" .. companions() .. " visitor=" .. tostring(SC.FirstMeeting.export().phase))
        if mode == "ask" then return save("ask") end
        local okay, reason = SC.Scenarios.choose(PAIR)
        if okay ~= true then return fail("choose", reason) end
        check("scenario_chosen_now", state() == "pair,chosen" and #seen.ran == 1 and seen.ran[1] == "pair"
            and saved().state == "chosen", state() .. " run=" .. table.concat(seen.ran, ","))
        return setPhase("scenario_arrivals", current)
    end

    if H.phase == "scenario_arrivals" then
        -- Where each stands when first seen, and whether the player sees it.
        for _, forename in ipairs({ "Nora", "Emil" }) do
            local record = named(forename)[1]
            if record and not s[forename] then
                s[forename] = { after = current - H.phaseStartedAt, meters = meters(record.actor),
                    seen = SC.GameplayUtil.canSee(player, record.actor),
                    floor = math.floor(record.actor:getZ()) == math.floor(player:getZ()) }
                note(string.lower(forename), string.format("after %d ms at %.1f m, seen=%s, same floor=%s",
                    s[forename].after, s[forename].meters, tostring(s[forename].seen), tostring(s[forename].floor)))
            end
        end
        if #seen.started == 0 then
            if waited(180000) then
                local people = saved() and saved().people or {}
                local parts = {}
                for _, person in ipairs(people) do
                    parts[#parts + 1] = tostring(person.key) .. "=" .. tostring(person.state) .. ":" .. tostring(person.reason)
                end
                return fail("arrivals", "no scenario.started after 180 s: " .. table.concat(parts, " "))
            end
            return
        end
        local event = seen.started[1]
        local nora, emil = named("Nora"), named("Emil")
        check("scenario_started", event.name == "pair" and #event.people == 2 and event.people[1].key == "nora"
                and event.people[1].outcome == "spawned" and event.people[2].key == "emil"
                and event.people[2].outcome == "spawned", tostring(event.name) .. " " .. describe(event.people))
        if #nora ~= 1 or #emil ~= 1 then
            return fail("people", "Nora x" .. #nora .. ", Emil x" .. #emil)
        end
        check("scenario_people", event.people[1].id == nora[1].id and event.people[2].id == emil[1].id
            and companions() == s.companionsBefore + 2, "companions=" .. companions())
        check("scenario_recruited", #seen.recruited == 2, "companion.recruited x" .. #seen.recruited)
        check("scenario_nora_near", s.Nora and s.Nora.meters <= 9 and s.Nora.floor,
            s.Nora and string.format("%.1f m", s.Nora.meters) or "never seen")
        check("scenario_emil_walks_in", s.Emil and s.Emil.meters > 3 and s.Emil.seen ~= true,
            s.Emil and string.format("%.1f m, seen=%s", s.Emil.meters, tostring(s.Emil.seen)) or "never seen")
        local bat = nora[1].actor:getInventory():containsTypeRecurse("BaseballBat")
        check("scenario_nora_kit", bat == true, "bat=" .. tostring(bat))
        local view = addon.people.get(event.people[1].id)
        note("nora_view", "trust=" .. tostring(view and view.relationship and view.relationship.trust))
        s.ids = { nora = nora[1].id, emil = emil[1].id }
        return setPhase("scenario_gather", current)
    end

    -- Both must reach the player as ordinary companions do.
    if H.phase == "scenario_gather" then
        local nora, emil = named("Nora")[1], named("Emil")[1]
        if not nora or not emil then return fail("gather", "someone is gone") end
        local first, second = meters(nora.actor), meters(emil.actor)
        if (first > 8 or second > 8) and not waited(150000) then return end
        check("scenario_gathered", first <= 8 and second <= 8, string.format("after %d s: Nora %.1f m, Emil %.1f m",
            math.floor((current - H.phaseStartedAt) / 1000), first, second))
        check("scenario_no_visitor", SC.FirstMeeting.export().phase ~= "seeking" and #seen.started == 1
            and #seen.recruited == 2, "visitor=" .. tostring(SC.FirstMeeting.export().phase))
        local proof = ModData.getOrCreate(PROOF)
        proof.nora, proof.emil = s.ids.nora, s.ids.emil
        return save("start")
    end

    if H.phase == "scenario_chosen" then
        if not waited(25000) then return end
        local proof = ModData.get(PROOF)
        if not proof then return fail("proof", "no proof from the earlier run") end
        check("scenario_reload_same", seen.ready == "pair,chosen" and state() == "pair,chosen"
                and SC.Scenarios.offer() == nil and saved() and saved().told == true,
            "at game.ready " .. tostring(seen.ready) .. " now " .. state())
        local nora, emil = named("Nora"), named("Emil")
        check("scenario_reload_people", #nora == 1 and #emil == 1 and nora[1].id == proof.nora
                and emil[1].id == proof.emil, "Nora x" .. #nora .. ", Emil x" .. #emil)
        check("scenario_reload_quiet", #seen.ran == 0 and #seen.started == 0 and #seen.recruited == 0,
            "run=" .. #seen.ran .. " started=" .. #seen.started .. " recruited=" .. #seen.recruited)
        return finish()
    end
end

SCRealSandboxHarnessProbes = SCRealSandboxHarnessProbes or {}
SCRealSandboxHarnessProbes.SCScenarioProbe = Probe
return Probe
