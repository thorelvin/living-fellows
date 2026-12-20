-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows
if not SC.SearchDefinition and type(require) == "function" then require "SCSearchDefinition" end
if not SC.FolkDefinition and type(require) == "function" then require "SCFolkDefinition" end
local version = "1.2"
local API = { version = version, deprecated = {} }
local Host = {}
SC.API, SC.ApiHost = API, Host

local records, ordered = {}, {}
local sealBinders, disableHooks = {}, {}
local versionNotices = {}
local sealed, hasAddons, collectionClosed = false, false, false

-- The dependency loads this shared module before add-on shared handlers.
-- Close registration when world initialization begins. SCBootstrap seals
-- and binds the collected registrations before binding its world store.
if Events and Events.OnInitGlobalModData then
    Events.OnInitGlobalModData.Add(function() collectionClosed = true end)
end

local function log(message)
    if type(print) == "function" then pcall(print, "[LivingFellows/api] " .. message) end
end

local function clockMs()
    if type(getTimestampMs) == "function" then
        local okay, now = pcall(getTimestampMs)
        if okay and type(now) == "number" then return now end
    end
    return os and type(os.clock) == "function" and math.floor(os.clock() * 1000) or 0
end

local function engineFlag(callback)
    if type(callback) ~= "function" then return false end
    local okay, enabled = pcall(callback)
    return okay and enabled == true
end

local function apiVersion(value)
    if type(value) ~= "string" or #value > 17 then return nil end
    local major, minor = string.match(value, "^([1-9]%d*)%.(%d+)$")
    if not minor or #minor > 1 and string.sub(minor, 1, 1) == "0" then return nil end
    return tonumber(major), tonumber(minor)
end

local major, minor = apiVersion(version)

local function supports(requested)
    local needsMajor, needsMinor = apiVersion(requested)
    return needsMajor == major and needsMinor <= minor
end

API.supports = supports

local function validText(value, cap)
    return type(value) == "string" and #value <= cap
        and string.find(value, "%S") ~= nil and string.find(value, "%c") == nil
end

local function validId(id)
    return type(id) == "string" and #id >= 3 and #id <= 48
        and string.match(id, "^[a-z0-9.%-]+$") ~= nil
end

local function sortedIds()
    local ids = {}
    for id in pairs(records) do ids[#ids + 1] = id end
    table.sort(ids)
    return ids
end

function API.addons()
    local result = {}
    for _, id in ipairs(sortedIds()) do
        local record = records[id]
        result[#result + 1] = { id = id, name = record.name, version = record.version }
    end
    return result
end

function Host.isActive(record)
    return record.bound == true and not record.disabled.all and SC.State ~= nil and SC.State.active == true
end

-- BEGIN GENERATED API CATALOG
local publicCatalog = {
    topics = {
        ["ambient.dusk"] = { voices = { ["brave"] = true, ["caring"] = true, ["cautious"] = true, ["common"] = true, ["low"] = true, ["practical"] = true }, placeholders = {  } },
        ["ambient.dusk.camp"] = { voices = { ["brave"] = true, ["caring"] = true, ["cautious"] = true, ["common"] = true, ["low"] = true, ["practical"] = true }, placeholders = {  } },
        ["ambient.fog"] = { voices = { ["brave"] = true, ["caring"] = true, ["cautious"] = true, ["common"] = true, ["low"] = true, ["practical"] = true }, placeholders = {  } },
        ["ambient.morning"] = { voices = { ["brave"] = true, ["caring"] = true, ["cautious"] = true, ["common"] = true, ["low"] = true, ["practical"] = true }, placeholders = {  } },
        ["ambient.rain"] = { voices = { ["brave"] = true, ["caring"] = true, ["cautious"] = true, ["common"] = true, ["low"] = true, ["practical"] = true }, placeholders = {  } },
        ["banter.crowd.yield"] = { voices = { ["brave"] = true, ["caring"] = true, ["cautious"] = true, ["common"] = true, ["practical"] = true, ["stressed"] = true }, placeholders = { [1] = true } },
        ["banter.follow"] = { voices = { ["brave"] = true, ["caring"] = true, ["cautious"] = true, ["common"] = true, ["hopeful"] = true, ["low"] = true, ["practical"] = true, ["steady"] = true, ["stressed"] = true }, placeholders = {  } },
        ["banter.routine"] = { voices = { ["brave"] = true, ["caring"] = true, ["cautious"] = true, ["common"] = true, ["hopeful"] = true, ["low"] = true, ["practical"] = true, ["steady"] = true, ["stressed"] = true }, placeholders = {  } },
        ["burial.dig.done"] = { voices = { ["brave"] = true, ["caring"] = true, ["common"] = true, ["low"] = true, ["practical"] = true }, placeholders = {  } },
        ["burial.dig.start"] = { voices = { ["brave"] = true, ["caring"] = true, ["cautious"] = true, ["common"] = true, ["low"] = true, ["practical"] = true, ["stressed"] = true }, placeholders = {  } },
        ["burial.fallen"] = { voices = { ["brave"] = true, ["caring"] = true, ["cautious"] = true, ["common"] = true, ["low"] = true, ["practical"] = true }, placeholders = { [1] = true } },
        ["combat.kill"] = { voices = { ["brave"] = true, ["caring"] = true, ["cautious"] = true, ["common"] = true, ["practical"] = true, ["registers.brave.steady"] = true, ["stressed"] = true }, placeholders = {  } },
        ["gestures.sneeze"] = { voices = { ["brave"] = true, ["caring"] = true, ["cautious"] = true, ["common"] = true, ["practical"] = true }, placeholders = {  } },
        ["gestures.stretch"] = { voices = { ["common"] = true }, placeholders = {  } },
        ["guidance.first_meeting"] = { voices = { ["common"] = true }, placeholders = {  } },
        ["guidance.recruit_hint"] = { voices = { ["common"] = true }, placeholders = {  } },
        ["power_night.comment"] = { voices = { ["brave"] = true, ["caring"] = true, ["cautious"] = true, ["common"] = true, ["practical"] = true }, placeholders = { [1] = true } },
        ["radio_work.found_female"] = { voices = { ["common"] = true }, placeholders = {  } },
        ["radio_work.found_male"] = { voices = { ["common"] = true }, placeholders = {  } },
        ["radio_work.quiet"] = { voices = { ["common"] = true }, placeholders = {  } },
        ["radio_work.start"] = { voices = { ["common"] = true }, placeholders = {  } },
        ["respects.act"] = { voices = { ["brave"] = true, ["caring"] = true, ["cautious"] = true, ["common"] = true, ["practical"] = true }, placeholders = {  } },
        ["respects.memento"] = { voices = { ["caring"] = true, ["common"] = true }, placeholders = { [1] = true } },
        ["study.open"] = { voices = { ["brave"] = true, ["caring"] = true, ["cautious"] = true, ["common"] = true, ["hopeful"] = true, ["low"] = true, ["practical"] = true, ["stressed"] = true }, placeholders = {  } },
        ["tales.open"] = { voices = { ["brave"] = true, ["caring"] = true, ["cautious"] = true, ["common"] = true, ["practical"] = true }, placeholders = { [1] = true } },
        ["voice.expedition.drive_home"] = { voices = { ["brave"] = true, ["caring"] = true, ["cautious"] = true, ["common"] = true, ["low"] = true, ["practical"] = true }, placeholders = {  } },
        ["voice.expedition.drive_out"] = { voices = { ["brave"] = true, ["caring"] = true, ["cautious"] = true, ["common"] = true, ["low"] = true, ["practical"] = true, ["stressed"] = true }, placeholders = {  } },
        ["voice.expedition.park_site"] = { voices = { ["brave"] = true, ["caring"] = true, ["cautious"] = true, ["common"] = true, ["practical"] = true }, placeholders = {  } },
        ["voice.expedition.turn_home.danger"] = { voices = { ["brave"] = true, ["caring"] = true, ["common"] = true }, placeholders = {  } },
        ["voice.expedition.turn_home.done"] = { voices = { ["brave"] = true, ["cautious"] = true, ["common"] = true }, placeholders = {  } },
        ["voice.expedition.turn_home.full"] = { voices = { ["common"] = true, ["practical"] = true }, placeholders = {  } },
        ["voice.expedition.turn_home.radio"] = { voices = { ["common"] = true }, placeholders = {  } },
        ["voice.job.done.dressings"] = { voices = { ["common"] = true }, placeholders = {  } },
        ["voice.job.done.store"] = { voices = { ["common"] = true, ["practical"] = true }, placeholders = {  } },
        ["voice.job.start.dressings"] = { voices = { ["common"] = true }, placeholders = {  } },
        ["voice.job.start.store"] = { voices = { ["caring"] = true, ["common"] = true, ["low"] = true, ["practical"] = true }, placeholders = {  } },
        ["voice.wood.chop"] = { voices = { ["brave"] = true, ["caring"] = true, ["cautious"] = true, ["common"] = true, ["low"] = true, ["practical"] = true, ["stressed"] = true }, placeholders = {  } },
        ["voice.wood.load"] = { voices = { ["brave"] = true, ["common"] = true, ["practical"] = true }, placeholders = {  } },
        ["voice.wood.timber"] = { voices = { ["brave"] = true, ["caring"] = true, ["cautious"] = true, ["common"] = true, ["low"] = true, ["practical"] = true }, placeholders = {  } },
    },
    events = {
        ["activity.finished"] = true,
        ["activity.started"] = true,
        ["companion.died"] = true,
        ["companion.left"] = true,
        ["companion.recruited"] = true,
        ["folk.met"] = true,
        ["folk.recruited"] = true,
        ["game.ready"] = true,
        ["job.finished"] = true,
        ["job.started"] = true,
        ["order.changed"] = true,
        ["trip.departed"] = true,
        ["trip.returned"] = true,
    },
    campRoles = {
        ["angler"] = true,
        ["builder"] = true,
        ["chef"] = true,
        ["corpsekeeper"] = true,
        ["farmer"] = true,
        ["forager"] = true,
        ["generalist"] = true,
        ["guard"] = true,
        ["maintainer"] = true,
        ["medic"] = true,
        ["quartermaster"] = true,
        ["trapper"] = true,
        ["woodcutter"] = true,
    },
    workPoses = {
        ["kneel"] = true,
        ["look_around"] = true,
        ["read"] = true,
        ["search"] = true,
        ["work_hands"] = true,
    },
    downtimeFamilies = {
        ["chores"] = true,
        ["habits"] = true,
        ["media"] = true,
        ["other"] = true,
        ["reading_and_writing"] = true,
        ["rest"] = true,
        ["the_dead"] = true,
        ["washing"] = true,
    },
    downtimePlaces = {
        ["bed"] = {},
        ["floor"] = { ["read"] = true, ["search"] = true, ["work_hands"] = true, },
        ["point"] = { ["kneel"] = true, ["look_around"] = true, ["read"] = true, ["search"] = true, ["work_hands"] = true, },
        ["seat"] = { ["read"] = true, ["search"] = true, ["work_hands"] = true, },
    },
    eventValues = {
        jobKinds = {
            ["barricade"] = true,
            ["build"] = true,
            ["camp_craft"] = true,
            ["clean"] = true,
            ["cook"] = true,
            ["craft_supply"] = true,
            ["farm"] = true,
            ["fetch"] = true,
            ["forage"] = true,
            ["gather_materials"] = true,
            ["generator_service"] = true,
            ["haul"] = true,
            ["inflate_tires"] = true,
            ["maintain"] = true,
            ["preserve"] = true,
            ["production"] = true,
            ["radio_work"] = true,
            ["refuel_generator"] = true,
            ["refuel_vehicle"] = true,
            ["repair"] = true,
            ["replace_bandage"] = true,
            ["sort"] = true,
            ["sort_floor"] = true,
            ["stack_logs"] = true,
            ["trap"] = true,
            ["trap_supply"] = true,
            ["unload_vehicle"] = true,
            ["wash_dressings"] = true,
            ["wash_vehicle"] = true,
        },
        activityIds = {
            ["away"] = true,
            ["combat"] = true,
            ["following"] = true,
            ["guarding"] = true,
            ["idle"] = true,
            ["moving"] = true,
            ["other"] = true,
            ["personal_care"] = true,
            ["resting"] = true,
            ["scavenging"] = true,
            ["social"] = true,
            ["unavailable"] = true,
            ["vehicle"] = true,
            ["working"] = true,
        },
        outcomes = {
            ["cancelled"] = true,
            ["completed"] = true,
            ["failed"] = true,
        },
    },
}
-- END GENERATED API CATALOG
Host.eventValues = publicCatalog.eventValues

local voiceDataLimits = { depth = 5, entries = 8192, stringBytes = 189 }

function Host.publicVoiceTopic(topic)
    return type(topic) == "string" and publicCatalog.topics[topic] ~= nil
end

local function voiceMarkers(line, contract)
    for marker in string.gmatch(line, "%%(%d+)") do
        local slot = tonumber(marker)
        if slot < 1 or slot > 16 or contract and contract.placeholders[slot] ~= true then
            return false
        end
    end
    return true
end

local function inspectVoiceLines(lines, voice, contract, tally)
    if contract and not contract.voices[voice] then return false, "voice_key_not_public" end
    if type(lines) ~= "table" or #lines == 0 then return false, "invalid_dialogue_lines" end
    for _, line in ipairs(lines) do
        local raw, clean = line, nil
        if type(line) == "table" then
            raw, clean = line[1], line.clean
            if type(clean) ~= "string" or clean == "" then return false, "invalid_dialogue_lines" end
        end
        if type(raw) ~= "string" or raw == "" then return false, "invalid_dialogue_lines" end
        if not voiceMarkers(raw, contract) or clean and not voiceMarkers(clean, contract) then
            return false, "dialogue_placeholder_unapproved"
        end
        if tally.seen[raw] then return false, "dialogue_line_duplicate" end
        tally.seen[raw] = true
        tally.lines = tally.lines + 1
    end
    return true
end

local function inspectVoiceRegisters(rows, contract, tally)
    if type(rows) ~= "table" then return false, "invalid_dialogue_lines" end
    for archetype, moods in pairs(rows) do
        if type(archetype) ~= "string" or type(moods) ~= "table" then
            return false, "invalid_dialogue_voice_key"
        end
        for mood, pool in pairs(moods) do
            if type(mood) ~= "string" then return false, "invalid_dialogue_voice_key" end
            local accepted, reason = inspectVoiceLines(pool, "registers." .. archetype .. "." .. mood, contract, tally)
            if not accepted then return false, reason end
        end
    end
    return true
end

local function inspectVoiceSpecification(spec, contract)
    local tally = { lines = 0, seen = {} }
    for voice, lines in pairs(spec) do
        if type(voice) ~= "string" then return nil, "invalid_dialogue_voice_key" end
        local accepted, reason
        if voice == "registers" then
            accepted, reason = inspectVoiceRegisters(lines, contract, tally)
        else
            accepted, reason = inspectVoiceLines(lines, voice, contract, tally)
        end
        if not accepted then return nil, reason end
    end
    if tally.lines == 0 then return nil, "invalid_dialogue_pool" end
    return tally.lines
end

local function validVoiceName(name)
    return type(name) == "string" and #name <= 48
        and string.match(name, "^[a-z0-9][a-z0-9_.%-]*$") ~= nil
end

local function queueVoice(record, kind, name, lines)
    local allowed, reason = Host.registrationAllowed()
    if not allowed then return false, reason end
    local topic, contract = name, nil
    if kind == "extend" then
        if not Host.publicVoiceTopic(topic) then return false, "topic_not_public" end
        contract = publicCatalog.topics[topic]
    else
        if not validVoiceName(name) then return false, "voice_name_invalid" end
        topic = record.id .. ":" .. name
    end

    local pending = record.voicePending
    if kind == "define" and pending and pending.names[topic] then return false, "voice_topic_taken" end
    if type(lines) ~= "table" then return false, "invalid_dialogue_pool" end
    local copy, why, entries = Host.copyData(lines, voiceDataLimits)
    if not copy then
        return false, (why == "api_data_entries" or why == "api_data_depth")
            and "voice_registration_limit" or "invalid_dialogue_lines"
    end
    if (pending and pending.entries or 0) + entries > voiceDataLimits.entries then
        return false, "voice_registration_limit"
    end
    local count, refusal = inspectVoiceSpecification(copy, contract)
    if not count then return false, refusal end

    -- All shared files load before the client Dialogue service. Its complete
    -- shape check also runs at seal for entries queued during that early window.
    local dialogue = SC.Dialogue
    if dialogue then
        local validate = kind == "extend" and dialogue.checkExtension or dialogue.validateSpecification
        if validate then
            local checked, invalid = validate(topic, copy)
            if not checked then return false, invalid end
        end
    end

    if not pending then
        pending = { names = {}, entries = 0, requests = {} }
        record.voicePending = pending
    end
    pending.requests[#pending.requests + 1] = {
        kind = kind, topic = topic, lines = copy, count = count,
    }
    pending.entries = pending.entries + entries
    if kind == "define" then
        pending.names[topic] = true
        return true, topic
    end
    return true
end

local function voiceHandle(record)
    return {
        extend = function(topic, lines) return queueVoice(record, "extend", topic, lines) end,
        define = function(name, lines) return queueVoice(record, "define", name, lines) end,
        say = function(companionId, topic, arguments)
            if Host.disabledReason(record, "voice") then return false, "addon_voice_disabled" end
            if not Host.isActive(record) or not Host.sayVoice then return false, "api_inactive" end
            local ran, spoken, reason = Host.guard(record, "voice", "voice.say",
                Host.sayVoice, record, companionId, topic, arguments)
            if not ran then return false, "speech_unavailable" end
            return spoken, reason
        end,
    }
end

local function setEvent(record, event, callback)
    if type(event) ~= "string" or not publicCatalog.events[event] then return false, "event_not_public" end
    if callback and Host.disabledReason(record, "events") then return false, "addon_disabled" end
    if Host.events then return Host.events.set(record, event, callback) end
    record.eventListeners = record.eventListeners or {}
    record.eventListeners[event] = callback
    return true
end

local function eventHandle(record)
    return {
        on = function(event, callback)
            if type(callback) ~= "function" then return false, "event_callback_invalid" end
            return setEvent(record, event, callback)
        end,
        off = function(event) return setEvent(record, event, nil) end,
    }
end

local function companionHandle(record)
    return {
        list = function()
            if Host.views and Host.isActive(record) then return Host.views.list() end
            return {}
        end,
        get = function(id)
            if Host.views and Host.isActive(record) then return Host.views.get(id) end
        end,
    }
end

local function saveHandle(record)
    return {
        section = function(definition)
            local allowed, reason = Host.registrationAllowed()
            if not allowed then return false, reason end
            if record.saveSection then return false, "save_section_taken" end
            if type(definition) ~= "table" or getmetatable(definition) ~= nil then
                return false, "save_section_invalid"
            end
            local entries, depth = definition.entries, definition.depth
            local capture, restore = definition.capture, definition.restore
            if type(entries) ~= "number" or entries < 1 or entries > 8192 or entries % 1 ~= 0
                or type(depth) ~= "number" or depth < 0 or depth > 8 or depth % 1 ~= 0
                or type(capture) ~= "function" or type(restore) ~= "function" then
                return false, "save_section_invalid"
            end
            record.saveSection = { capture = capture, restore = restore, limits = { entries = entries, depth = depth } }
            return true
        end,
    }
end

function Host.startRuntime(scheduler, performance)
    if Host.events then
        local okay = pcall(Host.events.startRuntime, scheduler, performance and performance.preciseNowMs)
        if not okay then log("event scheduler unavailable") end
    end
    if Host.jobs then
        local okay = pcall(Host.jobs.startRuntime, scheduler, performance)
        if not okay then log("job scheduler unavailable") end
    end
    if Host.views then Host.views.setPerformance(performance) end
    if Host.tasks then
        local okay, reason = pcall(Host.tasks.startRuntime, scheduler, performance)
        if not okay then
            local detail = type(reason) == "string" and string.gsub(string.sub(reason, 1, 256), "%c", " ")
                or "unknown error"
            log("task scheduler unavailable (" .. detail .. ")")
        end
    end
end

local function registerTask(record, definition)
    local allowed, reason = Host.registrationAllowed()
    if not allowed then return false, reason end
    if type(definition) ~= "table" or getmetatable(definition) ~= nil then
        return false, "task_definition_invalid"
    end
    local name, intervalMs, lane, run = definition.name, definition.intervalMs, definition.lane, definition.run
    if type(name) ~= "string" or #name > 48 or not string.match(name, "^[a-z0-9_%-]+$") then
        return false, "task_name_invalid"
    end
    if type(intervalMs) ~= "number" or not (intervalMs >= 250 and intervalMs < math.huge) then
        return false, "task_interval_invalid"
    end
    if lane ~= "normal" and lane ~= "background" then return false, "task_lane_invalid" end
    if type(run) ~= "function" then return false, "task_callback_invalid" end

    if not record.tasks then record.tasks, record.taskNames = {}, {} end
    if record.taskNames[name] then return false, "task_name_taken" end
    record.taskNames[name] = true
    record.tasks[#record.tasks + 1] = {
        name = name, intervalMs = math.floor(intervalMs), lane = lane, run = run,
        schedulerName = "addon." .. record.id .. "." .. name,
    }
    return true
end

local workDefinition = {
    jobFields = {
        name = true, label = true, affinity = true, outdoor = true, intervalMs = true,
        limit = true, retryMs = true, plan = true, finish = true,
    },
    downtimeFields = {
        name = true, label = true, family = true, place = true, pose = true,
        durationMs = true, cooldownMs = true, candidate = true, finish = true,
    },
    validName = function(name)
        return type(name) == "string" and #name <= 47 and string.match(name, "^[a-z0-9][a-z0-9_%-]*$") ~= nil
    end,
    validLabel = function(label)
        return validText(label, 48) and not string.find(label, "[^ -~]")
    end,
    validTime = function(value, minimum, maximum)
        return type(value) == "number" and value >= minimum and value <= (maximum or 9007199254740991)
            and value == math.floor(value)
    end,
    copyAffinity = function(weights)
        if type(weights) ~= "table" or getmetatable(weights) ~= nil then return nil end
        local copy, positive = {}, false
        for role, weight in pairs(weights) do
            if type(role) ~= "string" or not publicCatalog.campRoles[role]
                or type(weight) ~= "number" or weight < 0
                or weight > 25 or weight ~= weight then return nil end
            copy[role] = weight
            positive = positive or weight > 0
        end
        return positive and copy or nil
    end,
}

local function registerJob(record, definition)
    local allowed, reason = Host.registrationAllowed()
    if not allowed then return false, reason end
    if type(definition) ~= "table" or getmetatable(definition) ~= nil then
        return false, "invalid_job_definition"
    end
    for field in pairs(definition) do
        if not workDefinition.jobFields[field] then return false, "invalid_job_definition" end
    end
    local name, label = definition.name, definition.label
    if not workDefinition.validName(name) then return false, "invalid_name" end
    local kind = record.id .. ":" .. name
    if record.jobNames and record.jobNames[kind] then return false, "duplicate_kind" end
    if not workDefinition.validLabel(label) then return false, "invalid_job_definition" end
    local affinity = workDefinition.copyAffinity(definition.affinity)
    if not affinity then return false, "invalid_affinity" end
    local limit = definition.limit
    if type(limit) ~= "number" or not (limit == 1 or limit == 2 or limit == 3) then
        return false, "job_limit"
    end
    if not workDefinition.validTime(definition.intervalMs, 30000)
        or not workDefinition.validTime(definition.retryMs, 30000)
        or definition.outdoor ~= nil and type(definition.outdoor) ~= "boolean"
        or type(definition.plan) ~= "function"
        or definition.finish ~= nil and type(definition.finish) ~= "function" then
        return false, "invalid_job_definition"
    end

    record.jobNames = record.jobNames or {}
    record.jobDefinitions = record.jobDefinitions or {}
    record.jobNames[kind] = true
    record.jobDefinitions[#record.jobDefinitions + 1] = {
        kind = kind, label = label, affinity = affinity, outdoor = definition.outdoor == true,
        intervalMs = definition.intervalMs, limit = limit, retryMs = definition.retryMs,
        plan = definition.plan, finish = definition.finish,
    }
    return true
end

local function registerDowntime(record, definition)
    local allowed, reason = Host.registrationAllowed()
    if not allowed then return false, reason end
    if type(definition) ~= "table" or getmetatable(definition) ~= nil then
        return false, "invalid_downtime_definition"
    end
    for field in pairs(definition) do
        if not workDefinition.downtimeFields[field] then return false, "invalid_downtime_definition" end
    end
    local name, label = definition.name, definition.label
    if not workDefinition.validName(name) then return false, "invalid_name" end
    local kind = record.id .. ":" .. name
    if record.downtimeNames and record.downtimeNames[kind] then return false, "duplicate_kind" end
    local family, place, pose = definition.family, definition.place, definition.pose
    if type(family) ~= "string" or not publicCatalog.downtimeFamilies[family] then
        return false, "invalid_family"
    end
    if type(pose) ~= "string" or not publicCatalog.workPoses[pose] then return false, "unknown_pose" end
    local allowedPoses = type(place) == "string" and publicCatalog.downtimePlaces[place]
    if not allowedPoses or not workDefinition.validLabel(label)
        or not workDefinition.validTime(definition.durationMs, 1, 1200000)
        or not workDefinition.validTime(definition.cooldownMs, 0)
        or type(definition.candidate) ~= "function"
        or definition.finish ~= nil and type(definition.finish) ~= "function" then
        return false, "invalid_downtime_definition"
    end
    if not allowedPoses[pose] then return false, "pose_unavailable_for_place" end
    record.downtimeNames = record.downtimeNames or {}
    record.downtimeDefinitions = record.downtimeDefinitions or {}
    record.downtimeNames[kind] = true
    record.downtimeDefinitions[#record.downtimeDefinitions + 1] = {
        kind = kind, label = label, family = family, place = place, pose = pose,
        durationMs = definition.durationMs, cooldownMs = definition.cooldownMs,
        candidate = definition.candidate, finish = definition.finish,
    }
    return true
end

local searchFields = { name = true, label = true, items = true, roomContains = true,
    storage = true, maxQuantity = true }

local function registerSearch(record, definition)
    local allowed, reason = Host.registrationAllowed()
    if not allowed then return false, reason end
    if type(definition) ~= "table" or getmetatable(definition) ~= nil then
        return false, "trip_definition_invalid"
    end
    for field in pairs(definition) do
        if not searchFields[field] then return false, "trip_definition_invalid" end
    end
    local name, label = definition.name, definition.label
    if not workDefinition.validName(name) or not workDefinition.validLabel(label) then
        return false, "trip_definition_invalid"
    end
    local id = record.id .. ":" .. name
    if record.tripSearchIds and record.tripSearchIds[id] then return false, "trip_name_taken" end
    local schema = SC.SearchDefinition
    if record.tripSearches and #record.tripSearches >= schema.maxAdded then
        return false, "trip_limit_reached"
    end
    local entry, why = schema.copyOptions {
        id = id, label = label, items = definition.items, roomContains = definition.roomContains,
        storage = definition.storage, maxQuantity = definition.maxQuantity,
    }
    if not entry then return false, why end
    record.tripSearches = record.tripSearches or {}
    record.tripSearchIds = record.tripSearchIds or {}
    record.tripSearches[#record.tripSearches + 1] = entry
    record.tripSearchIds[id] = true
    return true
end

local function registerFolk(record, definition)
    local allowed, reason = Host.registrationAllowed()
    if not allowed then return false, reason end
    local schema = SC.FolkDefinition
    local entry = schema.copy(definition, record.id)
    if not entry then return false, "folk_definition_invalid" end
    if record.folkIds and record.folkIds[entry.id] then return false, "folk_name_taken" end
    if record.folkDefinitions and #record.folkDefinitions >= schema.maxAdded then
        return false, "folk_limit_reached"
    end
    record.folkDefinitions = record.folkDefinitions or {}
    record.folkIds = record.folkIds or {}
    record.folkDefinitions[#record.folkDefinitions + 1] = entry
    record.folkIds[entry.id] = true
    return true
end

function API.addon(definition)
    if sealed or collectionClosed then return nil, "api_sealed" end
    if type(definition) ~= "table" or getmetatable(definition) ~= nil then
        return nil, "addon_definition_invalid"
    end
    local id, name, addOnVersion, required = definition.id, definition.name, definition.version, definition.api
    if not validId(id) then return nil, "addon_id_invalid" end
    if records[id] then return nil, "addon_id_taken" end
    if not validText(name, 96) then return nil, "addon_name_invalid" end
    if not validText(addOnVersion, 32) then return nil, "addon_version_invalid" end
    if not apiVersion(required) then return nil, "addon_api_invalid" end
    if not supports(required) then
        local reason = "needs API " .. required .. "; this Living Fellows provides " .. version
        local key = id .. ":" .. required
        if not versionNotices[key] then
            versionNotices[key] = true
            log(id .. " " .. addOnVersion .. ": " .. reason)
        end
        return nil, reason
    end

    local record = {
        id = id, name = name, version = addOnVersion, api = required,
        errors = {}, lastErrorLog = {}, disabled = {},
    }
    records[id] = record
    hasAddons = true
    return {
        isActive = function() return Host.isActive(record) end,
        voice = voiceHandle(record),
        events = eventHandle(record),
        companions = companionHandle(record),
        tasks = { every = function(definition) return registerTask(record, definition) end },
        save = saveHandle(record),
        camp = { get = function()
            if Host.isActive(record) and Host.views then return Host.views.camp() end
            return nil
        end },
        jobs = { define = function(specification) return registerJob(record, specification) end },
        downtime = { define = function(specification) return registerDowntime(record, specification) end },
        trips = { search = function(specification) return registerSearch(record, specification) end },
        folk = { define = function(specification) return registerFolk(record, specification) end },
    }
end

function Host.registrationAllowed()
    if sealed or collectionClosed then return false, "api_sealed" end
    return true
end

function Host.hasAddons()
    return hasAddons
end

-- Only the API's binders use these private records.
function Host.ordered()
    return ordered
end

function Host.bindAtSeal(surface, callback)
    sealBinders[#sealBinders + 1] = { surface = surface, callback = callback }
end

function Host.onDisable(surface, callback)
    disableHooks[#disableHooks + 1] = { surface = surface, callback = callback }
end

function Host.disabledReason(record, surface)
    return record.disabled.all or record.disabled[surface]
end

function Host.disable(record, surface, reason)
    if Host.disabledReason(record, surface) then return end
    record.disabled[surface] = reason
    log(record.id .. " " .. record.version .. ": " .. surface .. " disabled (" .. reason .. ")")
    for _, hook in ipairs(disableHooks) do
        if surface == "all" or surface == hook.surface then pcall(hook.callback, record, reason) end
    end
end

local function callbackResult(record, surface, name, once, okay, ...)
    if okay then return true, ... end
    local failure = select(1, ...)
    local current = clockMs()
    local key = surface .. ":" .. name
    local last = record.lastErrorLog[key]
    if last == nil or not once and current - last >= 60000 then
        local detail = type(failure) == "string" and string.sub(failure, 1, 512) or type(failure)
        detail = string.gsub(detail, "%c", " ")
        record.lastErrorLog[key] = current
        log(record.id .. " " .. record.version .. ": " .. name .. " failed (" .. detail .. ")")
    end
    local count = (record.errors[surface] or 0) + 1
    record.errors[surface] = count
    if count >= 5 then Host.disable(record, surface, "callback_errors") end
    return false, "addon_callback_failed"
end

function Host.guard(record, surface, name, callback, ...)
    local disabled = Host.disabledReason(record, surface)
    if disabled then return false, disabled end
    return callbackResult(record, surface, name, false, pcall(callback, ...))
end

function Host.guardOnce(record, surface, name, callback, ...)
    local disabled = Host.disabledReason(record, surface)
    if disabled then return false, disabled end
    return callbackResult(record, surface, name, true, pcall(callback, ...))
end

local addSearchCategory

function Host.bindSearch(add)
    addSearchCategory = add
end

Host.bindAtSeal("trips", function(record, summary)
    local definitions = record.tripSearches
    if not definitions then return true end
    if type(addSearchCategory) ~= "function" then return false end
    local bound, refusals = 0, {}
    for _, entry in ipairs(definitions) do
        local accepted, reason = addSearchCategory(entry)
        if accepted == true then
            bound = bound + 1
        else
            refusals[#refusals + 1] = entry.id .. " (" .. (reason or "trip_definition_invalid") .. ")"
        end
    end
    summary.searches, record.tripSearchRefusals = bound, refusals
    return true
end)

local addFolk

function Host.bindFolk(add)
    addFolk = add
end

Host.bindAtSeal("folk", function(record, summary)
    local definitions = record.folkDefinitions
    if not definitions then return true end
    if type(addFolk) ~= "function" then return false end
    local bound, refusals = 0, {}
    for _, entry in ipairs(definitions) do
        local accepted, reason = addFolk(record, entry)
        if accepted == true then
            bound = bound + 1
        else
            refusals[#refusals + 1] = entry.id .. " (" .. (reason or "folk_definition_invalid") .. ")"
        end
    end
    summary.folk, record.folkRefusals = bound, refusals
    return true
end)

local function bindRecord(record)
    record.bound = true
    local summary = { lines = 0, listeners = 0 }
    for _, binder in ipairs(sealBinders) do
        local okay, accepted = pcall(binder.callback, record, summary)
        if not okay or accepted == false then Host.disable(record, binder.surface, "bind_failed") end
    end
    record.boundJobs, record.boundActivities = summary.jobs, summary.activities
    record.boundSearches, record.boundFolk = summary.searches, summary.folk
    return summary.lines, summary.listeners
end

function Host.seal()
    if sealed then return false, "api_sealed" end
    sealed = true
    if not Host.hasAddons() then return true end

    local multiplayer = engineFlag(isClient) or engineFlag(isServer)
    for _, id in ipairs(sortedIds()) do
        local record = records[id]
        ordered[#ordered + 1] = record
        local lines, listeners = 0, 0
        if not multiplayer then lines, listeners = bindRecord(record) end
        local summary = id .. " " .. record.version .. ": " .. lines .. (lines == 1 and " line, " or " lines, ")
            .. listeners .. (listeners == 1 and " listener" or " listeners")
        if record.tripSearches then
            summary = summary .. ", " .. (record.boundSearches or 0) .. "/" .. #record.tripSearches .. " Searches bound"
            if record.tripSearchRefusals and #record.tripSearchRefusals > 0 then
                summary = summary .. ", refused: " .. table.concat(record.tripSearchRefusals, ", ")
            end
        end
        if record.folkDefinitions then
            summary = summary .. ", " .. (record.boundFolk or 0) .. "/" .. #record.folkDefinitions .. " Folk bound"
            if record.folkRefusals and #record.folkRefusals > 0 then
                summary = summary .. ", refused: " .. table.concat(record.folkRefusals, ", ")
            end
        end
        log(summary)
    end
    return true
end

local function finite(value)
    return value == value and value ~= math.huge and value ~= -math.huge
end

local function plainCopy(value, budget, depth)
    if value == nil then return nil end
    budget.count = budget.count + 1
    if budget.count > budget.entries then return nil, "api_data_entries" end
    local kind = type(value)
    if kind == "boolean" then return value end
    if kind == "number" and finite(value) then return value end
    if kind == "string" then
        if #value <= budget.stringBytes then return value end
        return nil, "api_data_string"
    end
    if kind ~= "table" or getmetatable(value) ~= nil or budget.parents[value] then
        return nil, "api_data_invalid"
    end
    if depth > budget.depth then return nil, "api_data_depth" end
    local result = {}
    budget.parents[value] = true
    for key, child in pairs(value) do
        local keyType = type(key)
        if keyType == "string" then
            if #key > budget.stringBytes then return nil, "api_data_string" end
        elseif keyType ~= "number" or not finite(key) then
            return nil, "api_data_invalid"
        end
        local copied, reason = plainCopy(child, budget, depth + 1)
        if reason then return nil, reason end
        result[key] = copied
    end
    budget.parents[value] = nil
    return result
end

function Host.copyData(value, limits)
    local budget = {
        depth = limits and limits.depth or 8,
        entries = limits and limits.entries or 8192,
        stringBytes = limits and limits.stringBytes or 4096,
        count = 0, parents = {},
    }
    local copied, reason = plainCopy(value, budget, 0)
    return copied, reason, budget.count
end

return API
