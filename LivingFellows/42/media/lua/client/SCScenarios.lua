-- SPDX-License-Identifier: MIT
-- Add-on story starts (lf.scenarios.define).
--
-- A brand-new world with at least one story asks the player once (SCScenarioUI
-- is the window): one of the add-ons' stories, or none. The question stays
-- open across reloads until it is answered. A story's people then join as companions through SCPeople,
-- close to the player ("appear") or walking in from out of sight
-- ("walk_in"). An arrival without a safe spot is tried again for one game
-- day, also after a reload; after that the person counts as failed. When
-- everyone has joined or failed, the story's add-on gets scenario.started.
--
-- The answer lives in LF_AddonsV1.scenario (SCApiSave) and is written at
-- once, like SCPeople's own ledger, so one save never holds one without the
-- other:
--   { version = 1, state = "waiting" | "none" }
--   { version = 1, state = "chosen", id, at = world age in hours, told,
--     content = { setting = false, ... }, site = true for fixed posts,
--     people = { { key, state = "waiting" | "arriving" | "joined" | "failed",
--                  request, id, reason, at = optional assigned square,
--                  fracture = optional starting side pending arrival } } }
local SC = LivingFellows
local Scenarios = {}
SC.Scenarios = Scenarios

local VERSION, MAX_LISTED, MAX_PEOPLE = 1, 8, 4
-- LF's own stories stand after the add-ons' and don't use up their places.
local MAX_OWN = 2
local MAX_ROWS = MAX_LISTED + MAX_OWN
local NEW_WORLD_HOURS, ARRIVAL_HOURS = 1, 24
local RETRY_MS = 5000
-- The search for a spot near the player: how far, how many squares, and how
-- many of them get the full zombie check.
local SPOT_REACH, SPOT_SQUARES, SPOT_CHECKS = 6, 160, 4
local LABEL_BYTES, DESCRIPTION_BYTES, LOOK_BYTES = 48, 400, 120

local entries, byId = {}, {}
local store, ownerPresent, previewRows, setupQuestion
-- This world's record, or nil: never asked. unsaved: a change the store has
-- not taken yet.
local record, unsaved, fresh, returnPending
-- Only LF's own stories are there: a world that didn't pick one in the
-- new-game menu is never asked and keeps no record.
local quiet
local declined = {}
local retryAt, spotsUsed = -math.huge, {}

-- Refusals another try can't change.
local final = { spawn_invalid = true, spawn_key_taken = true, multiplayer_unsupported = true }
local personStates = { waiting = true, arriving = true, joined = true, failed = true }

local function U() return SC.GameplayUtil end

local function report(message, detail)
    local diagnostics = SC.Diagnostics
    if diagnostics and type(diagnostics.report) == "function" then
        diagnostics.report("scenarios", nil, message, tostring(detail))
    end
end

local function clock()
    return type(getGameTime) == "function" and getGameTime() or nil
end

local function worldHours()
    local hours, read = U().call(clock(), "getWorldAgeHours")
    if read and SC.StableValue.isFinite(hours) and hours >= 0 then return hours end
end

-- The game's world age counts from seven in the morning, so a world that
-- starts at nine already reads two hours old.
local function hoursSinceWorldStart()
    local hours = worldHours()
    local started, read = U().call(clock(), "getStartTimeOfDay")
    if not hours or not read or not SC.StableValue.isFinite(started) then return nil end
    return hours - (started >= 7 and started - 7 or started + 17)
end

local function isNewWorld()
    local persistence = SC.Persistence
    if not persistence or persistence.restoreStatus() ~= true or persistence.lastDocument() ~= nil then
        return false
    end
    local hours = hoursSinceWorldStart()
    return hours ~= nil and hours <= NEW_WORLD_HOURS
end

local function listed()
    local rows = {}
    for _, entry in ipairs(entries) do
        if entry.enabled() and not entry.own then rows[#rows + 1] = entry end
    end
    for _, entry in ipairs(entries) do
        if entry.enabled() and entry.own then rows[#rows + 1] = entry end
    end
    return rows
end

local function addonStories()
    local count = 0
    for _, entry in ipairs(entries) do if entry.enabled() and not entry.own then count = count + 1 end end
    return count
end

local function write(value)
    return store ~= nil and store.write(value) == true
end

-- A record another version or a damaged save left behind is never guessed
-- at: it stays as it is, and this world is not asked again.
local function readable(value)
    if type(value) ~= "table" or value.version ~= VERSION then return false end
    if value.state == "waiting" or value.state == "none" then return true end
    if value.state ~= "chosen" or not SC.StableValue.isAddonKind(value.id)
        or not SC.StableValue.isFinite(value.at) or value.at < 0
        or value.site ~= nil and value.site ~= true
        or value.told ~= nil and value.told ~= true or type(value.people) ~= "table" then return false end
    if value.content ~= nil then
        if type(value.content) ~= "table" or getmetatable(value.content) ~= nil then return false end
        for name, enabled in pairs(value.content) do
            if not SC.Config.storyFields[name] or enabled ~= false then return false end
        end
    end
    local count, keys = 0, {}
    for index, person in pairs(value.people) do
        count = count + 1
        if type(index) ~= "number" or index % 1 ~= 0 or index < 1 or index > MAX_PEOPLE
            or type(person) ~= "table" or not SC.StableValue.isAddonName(person.key) or keys[person.key]
            or (person.at ~= nil) ~= (value.site == true)
            or person.at ~= nil and not SC.StableValue.copyMovePost(person.at)
            or person.fracture ~= nil and ((person.fracture ~= "left" and person.fracture ~= "right")
                or (person.state ~= "waiting" and person.state ~= "arriving"))
            or person.bed ~= nil and (not person.fracture or not SC.GroupDefinition.copyPoint(person.bed))
            or not personStates[person.state]
            or person.state == "arriving" and type(person.request) ~= "number"
            or person.state == "joined" and not SC.Registry.isValidId(person.id)
            or person.reason ~= nil and (type(person.reason) ~= "string" or #person.reason > 64) then
            return false
        end
        keys[person.key] = true
    end
    return count == #value.people
end

-- Binds a checked definition (SCApiScenarioDefinitions). The game's loaded
-- data decides here whether its people can be made.
function Scenarios.define(entry)
    if byId[entry.id] then return false, "scenario_name_taken", "name" end
    local used = 0
    for _, known in ipairs(entries) do if (known.own == true) == (entry.own == true) then used = used + 1 end end
    if used >= (entry.own and MAX_OWN or MAX_LISTED) then return false, "scenario_limit_reached", "name" end
    if entry.outfit then
        local ok, index = pcall(SC.StoryOutfit.invalidItem, entry.outfit.clothes)
        if not ok then return false, "scenario_invalid", "outfit.clothes" end
        if index then return false, "scenario_invalid", "outfit.clothes[" .. index .. "]" end
    end
    entry.byKey = {}
    for index, person in ipairs(entry.people) do
        local setup, reason, path = SC.PeopleSetup.validate(person, entry.owner, true)
        if not setup then
            return false, reason == "text_key_not_found" and reason or "scenario_invalid",
                "people[" .. index .. "]." .. (path or "identity")
        end
        entry.byKey[person.key] = person
    end
    entries[#entries + 1] = entry
    byId[entry.id] = entry
    return true
end

-- answers: LF_AddonsV1.scenario's { read, write }; present(owner): false
-- when the add-on is missing or disabled.
function Scenarios.bindHost(answers, present)
    store, ownerPresent = answers, present
    SC.Config.bindStoryFilter(Scenarios.blocks)
end

-- Setup reads the registered declarations before the world exists. The
-- player can still change the companion limit in Custom Sandbox.
function Scenarios.bindPreview(provider)
    previewRows = provider
end

function Scenarios.preview()
    local rows = previewRows and previewRows(MAX_LISTED) or {}
    local own = SC.BroadcastStory and SC.BroadcastStory.rows() or {}
    for index = 1, math.min(#own, MAX_OWN) do rows[#rows + 1] = own[index] end
    return rows
end

local function checking()
    return returnPending or SC.StoryAdmission and SC.StoryAdmission.busy()
end

local function reject(id, reason, pending)
    returnPending = pending
    if not id then return end
    declined[id] = reason or "site_unsafe"
    quiet = nil
    if SC.ScenarioUI then SC.ScenarioUI.explainRejection(id) end
end

-- Once a session, after the world's saved data is read.
function Scenarios.start()
    Scenarios.reset()
    if not store then return end
    local saved, failure = store.read()
    if failure then report("story start unavailable", failure) return end
    if saved ~= nil then
        if readable(saved) then
            record = saved
            if record.state == "waiting" and SC.StoryAdmission then SC.StoryAdmission.recover(reject) end
        else
            report("story start record unreadable", type(saved) == "table" and saved.version)
        end
        return
    end
    if #listed() == 0 or not isNewWorld() then return end
    local question = { version = VERSION, state = "waiting" }
    quiet = addonStories() == 0 or nil
    if quiet or write(question) then record, setupQuestion, fresh = question, question, true end
end

local function offerRow(entry)
    local outfit
    if entry.outfit then
        outfit = { player = SC.AddonText.resolve(entry.outfit.player, LOOK_BYTES),
            partner = SC.AddonText.resolve(entry.outfit.partner, LOOK_BYTES), clothes = {} }
        for i, kind in ipairs(entry.outfit.clothes) do outfit.clothes[i] = kind end
    end
    return {
        outfit = outfit,
        id = entry.id, people = #entry.people, content = SC.Config.storyList(entry.content),
        label = SC.AddonText.resolve(entry.label, LABEL_BYTES),
        description = SC.AddonText.resolve(entry.description, DESCRIPTION_BYTES),
        site = entry.site and SC.AddonText.resolve(entry.site.label, LABEL_BYTES),
        siteKey = entry.siteKey,
    }
end

-- The stories to choose from now, in add-on load order, or nil when there is
-- nothing to ask. A row with a reason is shown but can't be picked.
function Scenarios.offer()
    if not record or quiet or record.state ~= "waiting" or checking() then return nil end
    local rows, limit = {}, U().config("maxCompanions")
    for index, entry in ipairs(listed()) do
        local row = offerRow(entry)
        if entry.site then row.reason = declined[entry.id] or (not fresh and "site_interrupted" or nil) end
        if #entry.people > limit then row.reason = "companion_limit_reached" end
        rows[index] = row
    end
    if #rows > 0 then return rows end
end

-- Returns the story's full ID and "chosen", or nil and waiting, none or
-- not_offered.
function Scenarios.current()
    if not record or quiet then return nil, "not_offered" end
    if record.state == "chosen" then return record.id, "chosen" end
    if record.state == "waiting" and #listed() == 0 then return nil, "not_offered" end
    return nil, record.state
end

-- Only a matching, live story can restrict this world. Check presence on
-- every affected read, including after a callback has disabled its owner.
local function selected()
    if not record or record.state ~= "chosen" then return nil end
    local entry = byId[record.id]
    if not entry or not entry.enabled() then return nil end
    if ownerPresent and ownerPresent(entry.owner) ~= true then return nil end
    return entry
end

function Scenarios.blocks(name)
    if not record or not record.content or record.content[name] ~= false then return false end
    return selected() ~= nil
end

local function contentOwner(owner, name)
    local entry = selected()
    if not entry or owner ~= entry.owner then return false, "scenario_not_chosen" end
    if type(name) ~= "string" or not SC.Config.storyFields[name] then return false, "content_name_invalid" end
    return true
end

-- Report the effective switch. Actual arrivals and terminal actions can
-- have additional requirements, such as available space or a drawer.
function Scenarios.getContent(owner, name)
    local allowed, reason = contentOwner(owner, name)
    if not allowed then return nil, reason end
    if record.content and record.content[name] == false then return false end
    if name == "strangeFolk" then return SC.Config.get("oddballsEnabled") == true end
    if name == "survivors" then return SC.Config.get("productionEncounterEnabled") == true end
    if name == "firstMeeting" then return SC.Config.get("firstMeetingEnabled") == true end
    if name == "households" then return SC.Config.get("factionEnabled") == true end
    if name == "bandits" then return SC.Config.get("banditFactionEnabled") == true end
    if name == "diaries" then return SC.Config.get("diaryEnabled") == true end
    if name == "nicknames" then return SC.Config.get("nicknamesEnabled") == true end
    if name == "famousNames" then return SC.Config.get("famousNamesakes") == true end
    if name == "intrusiveThoughts" then return SC.Config.get("intrusiveThoughtsEnabled") == true end
    if name == "emma" and SC.EmmaAccess then return SC.EmmaAccess.enabled() end
    if name == "lockedComputers" and SC.TerminalSystem then return SC.TerminalSystem.lockPercent() > 0 end
    if name == "rareComputers" and SC.TerminalPersonaDiscovery then return SC.TerminalPersonaDiscovery.level() ~= 1 end
    return nil, "api_unavailable"
end

-- A true value releases a restriction. Persist a separate copy first so
-- a refused write cannot change either the current world or future loads.
function Scenarios.setContent(owner, name, enabled)
    local allowed, reason = contentOwner(owner, name)
    if not allowed then return false, reason end
    if type(enabled) ~= "boolean" then return false, "content_value_invalid" end
    local prior = record.content or {}
    if (prior[name] ~= false) == enabled then return true end
    local content, answer = {}, {}
    for key, value in pairs(prior) do content[key] = value end
    if enabled then content[name] = nil else content[name] = false end
    for key, value in pairs(record) do answer[key] = value end
    answer.content = content
    if not write(answer) then return false, "save_storage_unavailable" end
    record.content = content
    return true
end

local function prevented(entry)
    if not entry or not entry.enabled() then return "scenario_not_found" end
    if #entry.people > U().config("maxCompanions") then return "companion_limit_reached" end
    if entry.site then
        if not fresh then return "site_interrupted" end
        if not ownerPresent or ownerPresent(entry.owner) ~= true then return "scenario_not_found" end
        return declined[entry.id]
    end
end

-- Only after arriving at the approved room can a site write an answer.
-- Keep the assigned posts across interruptions and subsequent arrival retries.
local function commit(entry, plan, dressing)
    if not record or record.state ~= "waiting" then return false, "scenario_not_waiting" end
    local reason = prevented(entry)
    if reason then return false, reason end
    if entry.site and (type(plan) ~= "table" or type(plan.people) ~= "table"
        or #plan.people ~= #entry.people) then return false, "site_unsafe" end
    local answer = { version = VERSION, state = "chosen", id = entry.id, at = worldHours() or 0, people = {} }
    if entry.site then answer.site = true end
    if entry.content then
        answer.content = {}
        for key, value in pairs(entry.content) do answer.content[key] = value end
    end
    for index, person in ipairs(entry.people) do
        local at = plan and SC.StableValue.copyMovePost(plan.people[index])
        if plan and not at then return false, "site_unsafe" end
        if (plan or person.fracture) and SC.People.find(entry.owner, person.key) then
            return false, "spawn_key_taken"
        end
        -- Keep the chosen side while waiting, even if the definition changes before arrival.
        answer.people[index] = { key = person.key, state = "waiting", at = at, fracture = person.fracture,
            bed = person.bed and SC.GroupDefinition.copyPoint(person.bed) or nil }
    end
    if not write(answer) then return false, "save_storage_unavailable" end
    record = answer
    -- Consent belongs to this one admission, not the saved story or its
    -- arrival retries. Clothing failure must never roll back an accepted site.
    if dressing then
        local ok, worn, detail = pcall(SC.StoryOutfit.apply, dressing, entry.outfit.clothes)
        if not ok or not worn then report("story outfit unavailable", detail or "clothes") end
    end
    -- current() already reads the answer. A failure in the add-on's own
    -- part doesn't take the people away or cause a second attempt.
    if entry.run then entry.run({ name = entry.name }) end
    return true
end

-- A fixed post or a starting injury belongs to a new arrival. The author
-- can still bring other people in from run().
function Scenarios.reservesPerson(owner, key)
    if not record or record.state ~= "chosen" or record.told or not key then return false end
    local entry = byId[record.id]
    if not entry or entry.owner ~= owner then return false end
    for _, person in ipairs(record.people) do
        if person.key == key and (record.site or person.fracture) then
            return person.state == "waiting" or person.state == "arriving"
        end
    end
    return false
end

-- The player's answer: a story's full ID, or nil for no story. A site
-- request dismisses the picker, but remains waiting during inspection.
local function choose(id, wear)
    if not record or record.state ~= "waiting" or checking() then return false, "scenario_not_waiting" end
    if quiet then
        if id == nil then record, quiet = nil, nil return true end
        -- The answer may need a way back after an interrupted start.
        if not write(record) then return false, "save_storage_unavailable" end
        quiet = nil
    end
    if id == nil then
        local answer = { version = VERSION, state = "none" }
        if not write(answer) then return false, "save_storage_unavailable" end
        record = answer
        return true
    end
    local entry = byId[id]
    if not entry or not entry.site then return commit(entry) end
    local reason = prevented(entry)
    if reason then return false, reason end
    local dressing = wear and entry.outfit and getSpecificPlayer(0) or nil
    local ok, why = SC.StoryAdmission.begin(entry, function(plan) return commit(entry, plan, dressing) end, reject)
    if not ok then reject(id, why) return false, why end
    return true
end

local function sameOutfit(shown, current)
    if not current then return shown == nil end
    if type(shown) ~= "table" or getmetatable(shown) ~= nil
        or not current.player or not current.partner
        or shown.player ~= current.player or shown.partner ~= current.partner
        or type(shown.clothes) ~= "table" or getmetatable(shown.clothes) ~= nil
        or not SC.StableValue.denseArray(shown.clothes, "outfit.clothes", nil, #current.clothes, #current.clothes) then
        return false
    end
    for field in pairs(shown) do if current[field] == nil then return false end end
    for i, kind in ipairs(current.clothes) do if shown.clothes[i] ~= kind then return false end end
    return true
end

-- A rejected definition can move later choices up the list at the seal.
-- Compare the selected ID and every fact shown to the player, not its index.
local function sameStory(row, entry)
    local current = offerRow(entry)
    if not current.label or not current.description
        or not sameOutfit(row.outfit, current.outfit)
        or row.site ~= current.site or row.siteKey ~= current.siteKey
        or row.label ~= current.label or row.description ~= current.description or row.people ~= current.people
        or type(row.content) ~= "table" or getmetatable(row.content) ~= nil
        or not SC.StableValue.denseArray(row.content, "content", nil, #current.content, #current.content) then
        return false
    end
    for field in pairs(row) do if current[field] == nil then return false end end
    for index, name in ipairs(current.content) do
        if row.content[index] ~= name then return false end
    end
    return true
end

-- Only the question created on this start may consume a setup answer.
-- An earlier world's saved question stays available to the in-world picker.
function Scenarios.applySetup(rows, id, wear)
    if not setupQuestion or record ~= setupQuestion then return false, "scenario_not_waiting" end
    setupQuestion = nil
    if type(rows) ~= "table" or getmetatable(rows) ~= nil
        or not SC.StableValue.denseArray(rows, "rows", nil, MAX_ROWS, 1) then
        return false, "scenario_not_found"
    end
    if id ~= nil then
        local entry = byId[id]
        if not entry or not entry.enabled() or not ownerPresent or ownerPresent(entry.owner) ~= true then
            return false, "scenario_not_found"
        end
        local selected
        for _, row in ipairs(rows) do
            if type(row) ~= "table" or getmetatable(row) ~= nil then return false, "scenario_not_found" end
            if row.id == id then
                if selected then return false, "scenario_not_found" end
                selected = row
            end
        end
        if not selected or not sameStory(selected, entry) then return false, "scenario_not_found" end
    end
    return choose(id, wear == true)
end

-- The fallback picker cannot opt in, including after a previous refusal.
function Scenarios.choose(id)
    return choose(id, false)
end

-- The add-on debug menu's Offer the story choice again: this world asks once
-- more. People who already came stay; the same story chosen again finds them.
function Scenarios.debugOffer()
    if not U().debugMode() then return false, "debug_mode_required" end
    if checking() then return false, "story_starting" end
    if addonStories() == 0 then return false, "no_stories" end
    for _, person in ipairs(record and record.people or {}) do
        if person.state == "waiting" or person.state == "arriving" then return false, "story_starting" end
    end
    local question = { version = VERSION, state = "waiting" }
    if not write(question) then return false, "save_storage_unavailable" end
    Scenarios.reset()
    record = question
    return true
end

-- How many stories the add-ons have now.
function Scenarios.count() return addonStories() end

-- LF's first visitor waits for the answer and for a story's people; the
-- first of them to join ends the visit for good (FirstMeeting.recruited).
function Scenarios.keepsVisitorAway()
    if not record or quiet then return false end
    if record.state == "waiting" then return checking() or #listed() > 0 end
    for _, person in ipairs(record.people or {}) do
        if person.state == "waiting" or person.state == "arriving" then return true end
    end
    return false
end

-- A free spot the player could walk to without opening anything, two to six
-- squares off if there is one: the same room, or the open ground outside.
local function spotNear(player)
    if U().call(player, "getVehicle") ~= nil then return nil, "square_unavailable" end
    local start = U().squareOf(player)
    local px, py, z = U().position(start)
    if px == nil then return nil, "square_unavailable" end
    local queue, seen, close, checks = { { start, px, py } }, { [px .. "," .. py] = true }, {}, 0
    local head = 1
    while head <= #queue and head <= SPOT_SQUARES do
        local square, x, y = queue[head][1], queue[head][2], queue[head][3]
        head = head + 1
        local reach = math.max(math.abs(x - px), math.abs(y - py))
        if reach > 0 and not spotsUsed[x .. "," .. y] and U().isClearActorSpawnSquare(square) then
            if reach == 1 then
                close[#close + 1] = square
            else
                checks = checks + 1
                if SC.SpawnSafety.checkArrival(square) then return { x = x, y = y, z = z } end
                if checks >= SPOT_CHECKS then return nil, "square_unsafe" end
            end
        end
        if reach < SPOT_REACH then
            for _, step in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
                local nx, ny = x + step[1], y + step[2]
                local key = nx .. "," .. ny
                local near = not seen[key] and U().gridSquare(nx, ny, z)
                if near and not U().edgeBlocked(square, near) then
                    seen[key] = true
                    queue[#queue + 1] = { near, nx, ny }
                end
            end
        end
    end
    -- A small room has nothing two squares off.
    for index = 1, math.min(#close, SPOT_CHECKS - checks) do
        if SC.SpawnSafety.checkArrival(close[index]) then
            local x, y = U().position(close[index])
            return { x = x, y = y, z = z }
        end
    end
    return nil, "square_unsafe"
end

local function change(person, state, field, value)
    if state == "joined" or state == "failed" then person.fracture, person.bed = nil, nil end
    person.state, person.request, person.id, person.reason = state, nil, nil, nil
    if field then person[field] = value end
    unsaved = true
end

local function join(person, id)
    change(person, "joined", "id", id)
    if SC.FirstMeeting then SC.FirstMeeting.recruited() end
end

local function refused(person, reason)
    if final[reason] then return change(person, "failed", "reason", reason) end
    if person.reason ~= reason then person.reason, unsaved = reason, true end
    -- Its turn comes as soon as an earlier arrival is through.
    if reason ~= "spawn_limit_reached" then retryAt = U().nowMs() + RETRY_MS end
end

local function bring(person, owner, definition, player)
    local at, blocked = person.at
    if at then
        if definition.how ~= "appear" then return refused(person, "spawn_invalid") end
        local square = U().gridSquare(at.x, at.y, at.z)
        if not square or not U().isClearActorSpawnSquare(square) or not SC.SpawnSafety.checkArrival(square) then
            return refused(person, "square_unsafe")
        end
    else
        at, blocked = spotNear(player)
    end
    if not at then return refused(person, blocked) end
    local handle, reason = SC.People.spawn({
        owner = owner, key = person.key, how = definition.how, at = at, recruited = true,
        identity = definition.identity, appearance = definition.appearance, health = definition.health,
        needs = definition.needs, kit = definition.kit, skills = definition.skills,
        weapon = definition.weapon, relationship = definition.relationship,
    }, nil, nil, owner, person.fracture, true, person.bed)
    if not handle then return refused(person, reason or "spawn_interrupted") end
    spotsUsed[at.x .. "," .. at.y] = true
    change(person, "arriving", "request", handle)
end

-- What became of an arrival, from SCPeople's own saved receipt, so it reads
-- the same after a reload.
local function followArrival(person)
    local state, detail = SC.People.spawnStatus(person.request)
    if state == "pending" then return end
    if state == "spawned" then return join(person, detail) end
    change(person, "waiting")
    refused(person, detail or "spawn_interrupted")
end

-- Someone with this person's key is already here or on the way: an arrival
-- whose answer never came back, or the add-on brought them itself.
local function alreadyHere(person, owner)
    local id = SC.People.find(owner, person.key)
    if not id then return false end
    local known = SC.Registry.byId(id)
    if known and known.recruited == true then join(person, id)
    elseif known then change(person, "failed", "reason", "spawn_key_taken") end
    return true
end

local function tell(owner, name)
    local people = {}
    for index, person in ipairs(record.people) do
        people[index] = { key = person.key, outcome = person.state == "joined" and "spawned" or "failed",
            id = person.id, reason = person.reason }
    end
    record.told, unsaved = true, true
    SC.Lifecycle.publishScenarioStarted(owner, name, people)
end

function Scenarios.pulse()
    if record and record.state == "chosen" and not record.told then
        local owner, name = string.match(record.id, "^([^:]+):(.+)$")
        local entry, here = byId[record.id], ownerPresent == nil or ownerPresent(owner) ~= false
        local hours = worldHours()
        local expired = hours ~= nil and hours - record.at >= ARRIVAL_HOURS
        local player = type(getSpecificPlayer) == "function" and getSpecificPlayer(0) or nil
        local tried, settled = false, true
        for _, person in ipairs(record.people) do
            if person.state == "arriving" then followArrival(person) end
            if person.state == "waiting" and not alreadyHere(person, owner) then
                local definition = entry and entry.byKey[person.key]
                if expired then
                    change(person, "failed", "reason", person.reason or "spawn_interrupted")
                elseif here and not definition then
                    -- The add-on's story changed since the player chose it.
                    change(person, "failed", "reason", "spawn_invalid")
                elseif here and player and not U().isDead(player) and not tried and U().nowMs() >= retryAt then
                    -- One arrival a pulse; the next one a second later.
                    tried = true
                    bring(person, owner, definition, player)
                end
            end
            if person.state == "waiting" or person.state == "arriving" then settled = false end
        end
        if settled and here then tell(owner, name) end
    end
    if unsaved and write(record) then unsaved = false end
end

function Scenarios.reset()
    if SC.StoryAdmission then SC.StoryAdmission.reset() end
    setupQuestion, fresh, declined, returnPending = nil, false, {}, nil
    quiet = nil
    record, unsaved, retryAt, spotsUsed = nil, false, -math.huge, {}
end

return Scenarios
