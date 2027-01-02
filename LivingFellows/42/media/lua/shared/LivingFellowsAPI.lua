-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows
if not SC.SearchDefinition and type(require) == "function" then require "SCSearchDefinition" end
if not SC.StableValue and type(require) == "function" then require "SCStableValue" end
if not SC.FolkDefinition and type(require) == "function" then require "SCFolkDefinition" end
if not SC.AddonText and type(require) == "function" then require "SCAddonText" end
if not SC.GroupDefinition and type(require) == "function" then require "SCGroupDefinition" end
local version = "1.2"
local API = { version = version, deprecated = {} }
local Host = {}
SC.API, SC.ApiHost = API, Host

local records, ordered = {}, {}
local sealBinders, disableHooks = {}, {}
local versionNotices = {}
local sealed, hasAddons, collectionClosed = false, false, false
-- Add-on groups queued by every add-on (lf.groups.define, 16 in all).
local groupTotal = 0

-- The dependency loads this shared module before add-on shared handlers.
-- Close registration when world initialization begins. SCBootstrap seals
-- and binds the collected registrations before binding its world store.
if Events and Events.OnInitGlobalModData then
    Events.OnInitGlobalModData.Add(function() collectionClosed = true end)
end

local function log(message)
    if type(print) == "function" then pcall(print, "[LivingFellows/api] " .. message) end
end

local function publicFieldPath(path)
    return string.gsub(string.sub(path, 1, 160), "%c", " ")
end

local function fieldFailure(owner, refused, reason, path, rule)
    path = publicFieldPath(path)
    log(owner .. ": " .. path .. " " .. rule)
    return refused, reason, path
end

local function registrationText(value, maximumBytes, path, checks, lineBreaks)
    local copy, reason, rule, pending = SC.AddonText.copy(value, maximumBytes, checks ~= nil, lineBreaks)
    if pending then
        checks[#checks + 1] = { value = copy, maximumBytes = maximumBytes, path = path, lineBreaks = lineBreaks }
    end
    return copy, reason, rule
end

local function checkQueuedText(owner, checks)
    for _, check in ipairs(checks) do
        if not (SCBridge and type(SCBridge.addonEnglishText) == "function") then
            return fieldFailure(owner, false, "api_unavailable", check.path,
                "translation reader unavailable for key (" .. check.value.translate .. ")")
        end
        local copy, reason, rule = SC.AddonText.copy(check.value, check.maximumBytes, false, check.lineBreaks)
        if not copy then
            return fieldFailure(owner, false, reason, check.path,
                rule .. (reason and " (" .. reason .. ")" or ""))
        end
    end
    return true
end

-- The ledger records each registration attempt in call order. Binders report
-- against the exact queued entry, including repeated extensions of one topic.
local Definitions = {}
do
    local queues = {
        dialogue = "dialogueDefinitions", downtime = "downtimeDefinitions", folk = "folkDefinitions",
        groups = "groupDefinitions", interactions = "interactionDefinitions", jobs = "jobDefinitions",
        notes = "noteDefinitions", npcs = "npcDefinitions", scenarios = "scenarioDefinitions", supplies = "tripSearches",
        targets = "targetDefinitions",
    }
    local work = { behaviors = true, orders = true, timedActions = true }

    function Definitions.workKind(kind)
        return work[kind]
    end

    local function queue(record, kind)
        if kind == "voice" then return record.voicePending.requests end
        if work[kind] then return record.workDefinitions[kind] end
        return record[queues[kind]]
    end

    local function track(record, kind, method, first, ...)
        local accepted, reason, path = ...
        local ledger = record.definitionLedger
        ledger.attempts = ledger.attempts + 1
        local queued = accepted ~= nil and accepted ~= false
        if not queued then
            if ledger.immediateRefusals >= 64 then return ... end
            ledger.immediateRefusals = ledger.immediateRefusals + 1
        end
        local name
        if kind == "voice" then
            name = first
        elseif type(first) == "table" then
            name = rawget(first, "name")
        end
        local usable = SC.StableValue.isAddonName(name)
        if method == "extend" then
            usable = type(name) == "string" and #name <= 96 and string.match(name, "^[a-z][a-z0-9_.]*$")
        end
        local row = { kind = kind == "notes" and "note" or kind, name = usable and name or nil, holdsName = queued,
            state = queued and "queued" or "refused", reason = reason, fieldPath = path }
        ledger.rows[#ledger.rows + 1] = row
        if queued then
            local entries = queue(record, kind)
            ledger.pending[entries[#entries]] = row
        end
        return ...
    end

    local function wrap(record, kind, method, register)
        return function(first, ...)
            return track(record, kind, method, first, register(first, ...))
        end
    end

    local function copy(record, row)
        local state, reason, path = row.state, row.reason, row.fieldPath
        if state ~= "refused" then
            local kind = row.kind == "supplies" and "trips" or row.kind == "note" and "notes" or row.kind
            local disabled = record.definitionUnavailable or Host.disabledReason(record, kind)
            if disabled then
                state = disabled == "multiplayer_unsupported" and "refused" or "disabled"
                reason, path = disabled, nil
            elseif state == "queued" and record.bound then
                state, reason = "disabled", "bind_failed"
            end
        end
        return { kind = row.kind, name = row.name, state = state, reason = reason, fieldPath = path }
    end

    function Definitions.install(record, handle)
        local ledger = { rows = {}, pending = {}, attempts = 0, immediateRefusals = 0 }
        record.definitionLedger = ledger
        for kind, surface in pairs(handle) do
            if type(surface) == "table" then
                for _, method in ipairs({ "define", "extend" }) do
                    if type(surface[method]) == "function" then
                        assert(queues[kind] or work[kind] or kind == "voice", "untracked API definition kind")
                        surface[method] = wrap(record, kind, method, surface[method])
                    end
                end
            end
        end
        handle.definitions = {
            validate = function(kind, definition) return Definitions.validate(record, kind, definition) end,
            limits = function(kind) return Definitions.limits(kind) end,
            list = function()
                local rows = {}
                for index, row in ipairs(ledger.rows) do rows[index] = copy(record, row) end
                return rows
            end,
            get = function(kind, name)
                local first
                if type(kind) == "string" and type(name) == "string" then
                    for _, row in ipairs(ledger.rows) do
                        if row.kind == kind and row.name == name then
                            if row.holdsName then return copy(record, row) end
                            first = first or row
                        end
                    end
                end
                if first then return copy(record, first) end
                return nil, "definition_not_found"
            end,
        }
    end

    function Definitions.report(record, entry, accepted, reason, path)
        local ledger = record.definitionLedger
        local row = ledger and ledger.pending and ledger.pending[entry]
        if not row then return end
        row.state = accepted and "ready" or "refused"
        row.reason, row.fieldPath = reason, path and publicFieldPath(path)
    end

    function Definitions.summary(record)
        local ready, issues = 0, {}
        local ledger = record.definitionLedger
        for _, row in ipairs(ledger and ledger.rows or {}) do
            local status = copy(record, row)
            if status.state == "ready" then
                ready = ready + 1
            else
                local detail = status.reason and " (" .. status.reason
                    .. (status.fieldPath and " at " .. status.fieldPath or "") .. ")" or ""
                issues[#issues + 1] = { state = status.state,
                    text = status.kind .. (status.name and " " .. status.name or "") .. detail }
            end
        end
        return ready .. " of " .. (ledger and ledger.attempts or 0) .. " definitions ready", issues
    end
end

Host.reportDefinition = Definitions.report
Host.definitionSummary = Definitions.summary

local function unexpectedField(value, fields)
    local first
    for field in pairs(value) do
        if not fields[field] then
            if type(field) ~= "string" then return "definition" end
            if not first or field < first then first = field end
        end
    end
    return first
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
-- Set only by Host.preview, which test harnesses call while the next minor
-- version is being built. Play never opens it.
local previewMinor

local function supports(requested)
    local needsMajor, needsMinor = apiVersion(requested)
    return needsMajor == major and needsMinor <= minor
end

local function registrationSupports(requested)
    local needsMajor, needsMinor = apiVersion(requested)
    return needsMajor == major and needsMinor ~= nil
        and (needsMinor <= minor or previewMinor ~= nil and needsMinor <= previewMinor)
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

-- An add-on's name in the player's language.
function Host.addonName(record)
    return SC.AddonText.resolve(record.name, 96) or record.id
end

-- Installed add-ons LF turned away as a whole, by id, for the Support page.
-- newer: made for a later API.
Host.refusedAddons = {}

local function refuseAddon(record, newer)
    Host.refusedAddons[record.id] = { id = record.id, name = record.name, version = record.version,
        api = record.api, newer = newer, definitionLedger = record.definitionLedger,
        definitionUnavailable = record.definitionUnavailable, disabled = {} }
end

function API.addons()
    local result = {}
    for _, id in ipairs(sortedIds()) do
        local record = records[id]
        result[#result + 1] = { id = id, name = Host.addonName(record), version = record.version }
    end
    return result
end

-- Test hook for the version being built: lets API.addon accept the next
-- minor version before it is published. Only before the first add-on
-- registers; API.supports and API.version never change.
function Host.preview(requested)
    local needsMajor, needsMinor = apiVersion(requested)
    if hasAddons or sealed or collectionClosed or needsMajor ~= major or needsMinor ~= minor + 1 then
        return false
    end
    previewMinor = needsMinor
    return true
end

Host.fieldFailure = fieldFailure
Host.registrationText = registrationText
Host.checkQueuedText = checkQueuedText
Host.unexpectedField = unexpectedField

-- Drafts share each registration copier but stop before looking up translations,
-- reserving names or recording attempts. Only real registrations reach the ledger.
local draftHost = {
    unexpectedField = unexpectedField,
    registrationText = function(value, maximumBytes, path, checks, lineBreaks)
        return SC.AddonText.copyShape(value, maximumBytes, lineBreaks)
    end,
}

function Host.copyGroupDraft(record, definition)
    local entry, reason, path, rule = SC.GroupDefinition.copy(definition, record.id, draftHost.registrationText)
    if not entry then return nil, reason, publicFieldPath(path), rule end
    return entry
end

function Definitions.validate(record, kind, definition)
    local entry, reason, path
    if kind == "groups" then
        entry, reason, path = Host.copyGroupDraft(record, definition)
    elseif kind == "dialogue" then
        entry, reason, path = SC.ApiDialogueDefinitions.copy(draftHost, definition)
    elseif kind == "npcs" then
        entry, reason, path = SC.ApiNpcDefinitions.copy(record, definition)
    elseif kind == "scenarios" then
        entry, reason, path = SC.ApiScenarioDefinitions.copy(draftHost, record, definition)
    elseif kind == "note" then
        if not SC.ApiNotes then require "SCApiNotes" end
        entry, reason, path = SC.ApiNotes.copy(draftHost, definition)
    elseif kind == "folk" then
        entry, reason, path = SC.FolkDefinition.copy(definition, record.id, draftHost.registrationText)
    else
        return false, "definition_kind_unsupported", "kind"
    end
    if entry then return true end
    return false, reason, (publicFieldPath(path))
end

function Definitions.limits(kind)
    if kind == "groups" then return SC.GroupDefinition.limits() end
    if kind == "dialogue" then return SC.ApiDialogueDefinitions.limits() end
    return nil, "definition_kind_unsupported"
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
        ["combat.kill"] = { voices = { ["brave"] = true, ["caring"] = true, ["cautious"] = true, ["common"] = true, ["personalityMoods.brave.steady"] = true, ["practical"] = true, ["stressed"] = true }, placeholders = {  } },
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
        ["clear.finished"] = true,
        ["companion.died"] = true,
        ["companion.left"] = true,
        ["companion.recruited"] = true,
        ["dialogue.closed"] = true,
        ["escort.finished"] = true,
        ["folk.met"] = true,
        ["folk.recruited"] = true,
        ["game.ready"] = true,
        ["group.appeared"] = true,
        ["group.changed"] = true,
        ["group.gone"] = true,
        ["group.met"] = true,
        ["health.changed"] = true,
        ["inventory.transferred"] = true,
        ["job.finished"] = true,
        ["job.started"] = true,
        ["move.finished"] = true,
        ["move.reached"] = true,
        ["note.read"] = true,
        ["order.changed"] = true,
        ["person.died"] = true,
        ["person.left"] = true,
        ["place.entered"] = true,
        ["place.found"] = true,
        ["place.left"] = true,
        ["quest.dropped"] = true,
        ["relationship.changed"] = true,
        ["rescue.changed"] = true,
        ["scenario.started"] = true,
        ["scene.finished"] = true,
        ["spawn.finished"] = true,
        ["standoff.finished"] = true,
        ["timer.finished"] = true,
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

local voiceKeys = {
    common = true, brave = true, cautious = true, caring = true, practical = true,
    hopeful = true, low = true, steady = true, stressed = true,
    bond_cautious = true, bond_ally = true, bond_trusted = true, bond_close = true, bond_family = true,
}
local voiceReasons = {
    invalid_dialogue_pool = "voice_pool_invalid",
    invalid_dialogue_voice_key = "voice_key_invalid",
    invalid_dialogue_lines = "voice_lines_invalid",
    dialogue_line_duplicate = "voice_line_taken",
}

function Host.voiceRegistrationReason(reason)
    return voiceReasons[reason] or reason
end

local function voiceMarkers(line, contract)
    local slots = {}
    for marker in string.gmatch(line, "%%(%d+)") do
        local slot = tonumber(marker)
        if slot < 1 or slot > 16 or contract and contract.placeholders[slot] ~= true then return nil end
        slots[slot] = true
    end
    return slots
end

local function sameVoiceSlots(slots, cleanSlots)
    if not cleanSlots then return false end
    for slot in pairs(slots) do if not cleanSlots[slot] then return false end end
    for slot in pairs(cleanSlots) do if not slots[slot] then return false end end
    return true
end

local function inspectVoiceLines(lines, voice, contract, tally)
    local field = "lines." .. voice
    if contract and not contract.voices[voice] then
        return false, "voice_key_not_public", field, "is not offered for this topic"
    end
    local dense, count = SC.StableValue.denseArray(lines, field, nil, nil, 1)
    if not dense then return false, "voice_lines_invalid", field, "must be a nonempty list of lines" end
    for index = 1, count do
        local line = lines[index]
        local path = field .. "[" .. index .. "]"
        local raw, clean = line, nil
        local pair = type(line) == "table" and not SC.StableValue.addonTextKey(line)
        if pair then
            raw, clean = line[1], line.clean
            for key in pairs(line) do
                if key ~= 1 and key ~= "clean" then
                    return false, "voice_lines_invalid", path, "may contain only the line and its clean twin"
                end
            end
        end
        local checked, rawReason, rawRule = registrationText(raw, 189, path, tally.checks)
        if not checked then return false, rawReason or "voice_lines_invalid", path, rawRule end
        local english = SC.AddonText.english(checked, 189)
        local slots = english and voiceMarkers(english, contract)
        if english and not slots then
            return false, "voice_placeholder_invalid", path, "must use only the topic's numbered placeholders"
        end
        if pair then
            local twin, cleanReason, cleanRule = registrationText(clean, 189, path .. ".clean", tally.checks)
            if not twin then
                return false, cleanReason or "voice_lines_invalid", path .. ".clean", cleanRule
            end
            local cleanEnglish = SC.AddonText.english(twin, 189)
            local cleanSlots = cleanEnglish and voiceMarkers(cleanEnglish, contract)
            if cleanEnglish and (not cleanSlots or slots and not sameVoiceSlots(slots, cleanSlots)) then
                return false, "voice_placeholder_invalid", path .. ".clean",
                    "must use the same numbered placeholders as the original line"
            end
            lines[index] = { checked, clean = twin }
        else
            lines[index] = checked
        end
        local identity = SC.AddonText.identity(checked) or checked
        if tally.seen[identity] then return false, "voice_line_taken", path, "duplicates another line" end
        tally.seen[identity] = true
        tally.lines = tally.lines + 1
    end
    return true
end

local function inspectVoiceSpecification(spec, contract, checks)
    local tally = { lines = 0, seen = {}, checks = checks }
    local keys = {}
    for voice in pairs(spec) do
        if type(voice) ~= "string" then
            return nil, "voice_key_invalid", "lines", "must use named voice keys"
        end
        keys[#keys + 1] = voice
    end
    table.sort(keys)
    for _, voice in ipairs(keys) do
        local lines = spec[voice]
        local accepted, reason, path, rule
        if voice == "personalityMoods" then
            local moods = type(lines) == "table" and lines.brave
            if type(moods) ~= "table" or not moods.steady
                or unexpectedField(lines, { brave = true }) or unexpectedField(moods, { steady = true }) then
                return nil, "voice_key_invalid", "lines.personalityMoods",
                    "must use the supported brave.steady mood key"
            end
            accepted, reason, path, rule = inspectVoiceLines(moods.steady, "personalityMoods.brave.steady",
                contract, tally)
        elseif voiceKeys[voice] then
            accepted, reason, path, rule = inspectVoiceLines(lines, voice, contract, tally)
        else
            return nil, "voice_key_invalid", "lines." .. voice, "is not a supported voice key"
        end
        if not accepted then return nil, reason, path, rule end
    end
    if tally.lines == 0 then return nil, "voice_pool_invalid", "lines", "must declare at least one line" end
    return tally.lines
end

local function queueVoice(record, kind, name, lines)
    local refused
    if kind == "extend" then refused = false end
    local function reject(reason, path, rule)
        return fieldFailure(record.id, refused, reason, path, rule)
    end
    local allowed, reason = Host.registrationAllowed()
    if not allowed then return refused, reason end
    local topic, contract = name, nil
    if kind == "extend" then
        if not Host.publicVoiceTopic(topic) then
            return reject("voice_topic_not_public", "topic", "must be a public built-in voice topic")
        end
        contract = publicCatalog.topics[topic]
    else
        if not SC.StableValue.isAddonName(name) then
            return reject("voice_name_invalid", "name", "must use the local name format")
        end
        topic = record.id .. ":" .. name
    end

    local pending = record.voicePending
    if kind == "define" and pending and pending.names[topic] then
        return reject("voice_topic_taken", "name", "is already queued")
    end
    if type(lines) ~= "table" or getmetatable(lines) ~= nil then
        return reject("voice_pool_invalid", "lines", "must be a plain table of voice pools")
    end
    local copy, why, entries = Host.copyData(lines, voiceDataLimits)
    if not copy then
        if why == "api_data_entries" or why == "api_data_depth" then return refused, "voice_limit_reached" end
        return reject("voice_lines_invalid", "lines", "must contain only plain line data")
    end
    if (pending and pending.entries or 0) + entries > voiceDataLimits.entries then
        return refused, "voice_limit_reached"
    end
    local translationChecks = {}
    local count, reason, path, rule = inspectVoiceSpecification(copy, contract, translationChecks)
    if not count then return reject(reason, path, rule) end

    -- The private Dialogue registry retains its stock voice key and priority.
    local deferred = #translationChecks > 0
    if not deferred then copy.registers, copy.personalityMoods = copy.personalityMoods, nil end
    local dialogue = SC.Dialogue
    if dialogue and not deferred then
        local validate = kind == "extend" and dialogue.checkExtension or dialogue.validateSpecification
        if validate then
            local checked, invalid = validate(topic, copy)
            if not checked then
                local publicReason = Host.voiceRegistrationReason(invalid) or "voice_lines_invalid"
                local rule = publicReason == "voice_line_taken" and "contains a line already in the topic"
                    or "must match the registered voice pool shape"
                return reject(publicReason, "lines", rule)
            end
        end
    end

    if not pending then
        pending = { names = {}, entries = 0, requests = {} }
        record.voicePending = pending
    end
    pending.requests[#pending.requests + 1] = {
        kind = kind, topic = topic, lines = copy, count = count,
        translationChecks = deferred and translationChecks or nil,
    }
    pending.entries = pending.entries + entries
    if kind == "define" then
        pending.names[topic] = true
        return topic
    end
    return true
end

local function voiceHandle(record)
    return {
        extend = function(topic, lines) return queueVoice(record, "extend", topic, lines) end,
        define = function(name, lines) return queueVoice(record, "define", name, lines) end,
        say = function(companionId, topic, arguments)
            if Host.disabledReason(record, "voice") then return false, "voice_disabled" end
            if not Host.isActive(record) or not Host.sayVoice then return false, "api_unavailable" end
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
            if not Host.isActive(record) or not Host.views then return nil end
            return Host.views.readCompanion(id)
        end,
    }
end

-- Timers use world hours and belong to the requesting add-on.
local function timerCall(record, name, refused, ...)
    local timers = SC.ApiTimers
    if timers then return timers[name](record, ...) end
    return refused, "api_unavailable"
end

local function timersHandle(record)
    return {
        start = function(name, hours) return timerCall(record, "start", false, name, hours) end,
        stop = function(name) return timerCall(record, "stop", false, name) end,
        get = function(name) return timerCall(record, "get", nil, name) end,
    }
end

-- lf.inventory: exact-item exchange with a companion or resident (SCApiInventory).
local function inventoryCall(record, name, refused, ...)
    local inventory = SC.ApiInventory
    if inventory then return inventory[name](record, ...) end
    return refused, "api_unavailable"
end

local function inventoryHandle(record)
    return {
        list = function(id) return inventoryCall(record, "list", nil, id) end,
        exchange = function(id, request) return inventoryCall(record, "exchange", nil, id, request) end,
        status = function(receipt) return inventoryCall(record, "status", "unknown", receipt) end,
    }
end

-- lf.places: watched spots, place words, clearing and protection
-- (SCApiPlaces).
local function placesCall(record, name, refused, ...)
    local places = SC.ApiPlaces
    if places then return places[name](record, ...) end
    return refused, "api_unavailable"
end

local function placesHandle(record)
    return {
        watch = function(area, onEnter, onLeave) return placesCall(record, "watch", nil, area, onEnter, onLeave) end,
        unwatch = function(handle) return placesCall(record, "unwatch", false, handle) end,
        trackZone = function(name, area) return placesCall(record, "trackZone", false, name, area) end,
        zoneStatus = function(name) return placesCall(record, "zoneStatus", nil, name) end,
        stopZone = function(name) return placesCall(record, "stopZone", false, name) end,
        describe = function(point) return placesCall(record, "describe", nil, point) end,
        inspect = function(point) return placesCall(record, "inspect", nil, point) end,
        door = function(point, side) return placesCall(record, "door", nil, point, side) end,
        stove = function(point) return placesCall(record, "stove", nil, point) end,
        find = function(options) return placesCall(record, "find", nil, options) end,
        prepare = function(request) return placesCall(record, "prepare", false, request) end,
        prepareStatus = function(name) return placesCall(record, "prepareStatus", nil, name) end,
        clear = function(area, onFinished) return placesCall(record, "clear", nil, area, onFinished) end,
        clearStatus = function(handle) return placesCall(record, "clearStatus", nil, handle) end,
        protect = function(point, options) return placesCall(record, "protect", nil, point, options) end,
        release = function(handle) return placesCall(record, "release", false, handle) end,
        protectStatus = function(handle) return placesCall(record, "protectStatus", nil, handle) end,
    }
end

-- lf.quests: the world notebook (SCApiQuests).
local function questCall(record, method, refused, ...)
    local api = SC.ApiQuests
    if api then return api.call(record, method, refused, ...) end
    return refused, "api_unavailable"
end

local function questHandle(record)
    return {
        set = function(name, entry) return questCall(record, "set", false, name, entry) end,
        finish = function(name, outcome) return questCall(record, "finish", false, name, outcome) end,
        remove = function(name) return questCall(record, "remove", false, name) end,
        get = function(name) return questCall(record, "get", nil, name) end,
        list = function() return questCall(record, "list", nil) end,
    }
end

-- lf.dialogue: conversations. Definitions queue at file load
-- (SCApiDialogueDefinitions); open runs through SCApiDialogue.
local function dialogueHandle(record)
    if not SC.ApiDialogueDefinitions then require "SCApiDialogueDefinitions" end
    return {
        define = function(definition) return SC.ApiDialogueDefinitions.define(record, definition) end,
        open = function(id, name, options)
            local dialogue = SC.ApiDialogue
            if dialogue then return dialogue.open(record, id, name, options) end
            return false, "api_unavailable"
        end,
    }
end

-- lf.people: escorts (SCApiPeopleEscort).
local function escortCall(record, name, refused, ...)
    local escort = SC.ApiPeopleEscort
    if escort then return escort[name](record, ...) end
    return refused, "api_unavailable"
end

local function addEscorts(people, record)
    people.escort = function(id, target, onFinished)
        return escortCall(record, "escort", nil, id, target, onFinished)
    end
    people.stopEscort = function(handle) return escortCall(record, "stopEscort", false, handle) end
    people.escortStatus = function(handle) return escortCall(record, "escortStatus", nil, handle) end
    people.say = function(id, text) return escortCall(record, "say", false, id, text) end
    people.playScene = function(scene, onFinished) return escortCall(record, "playScene", nil, scene, onFinished) end
    people.stopScene = function(handle) return escortCall(record, "stopScene", false, handle) end
    people.sceneStatus = function(handle) return escortCall(record, "sceneStatus", nil, handle) end
    people.leave = function(id) return escortCall(record, "leave", nil, id) end
    people.standoff = function(ids, demand, onFinished)
        return escortCall(record, "standoff", nil, ids, demand, onFinished)
    end
    people.stopStandoff = function(handle) return escortCall(record, "stopStandoff", false, handle) end
    people.standoffStatus = function(handle) return escortCall(record, "standoffStatus", nil, handle) end
end

-- lf.folk.get: one of the add-on's own Folk by local name.
local function folkGet(record, name)
    local folk = SC.ApiFolk
    if folk then return folk.get(record, name) end
    return nil, "api_unavailable"
end

-- lf.groups.get: one of the add-on's own groups by local name.
local function groupGet(record, name)
    local groups = SC.ApiGroups
    if groups then return groups.get(record, name) end
    return nil, "api_unavailable"
end

-- lf.player: a thought above the player and safe wounds (SCApiPlayer).
local function playerHandle(record)
    local function playerCall(name, ...)
        local player = SC.ApiPlayer
        if player then return player[name](record, ...) end
        return nil, "api_unavailable"
    end
    return {
        think = function(text) return playerCall("think", text) end,
        hurt = function(wounds) return playerCall("hurt", wounds) end,
    }
end

-- lf.companions: moves, built-in orders and emotes (SCApiCompanionControl).
local function controlCall(record, name, refused, ...)
    local control = SC.ApiCompanionControl
    if control then return control[name](record, ...) end
    return refused, "api_unavailable"
end

-- The handle fixes the scope. Extra arguments from a caller cannot change it.
local function addMoves(surface, record, people)
    surface.moveTo = function(id, target, onFinished)
        return controlCall(record, "moveTo", nil, id, target, onFinished, people)
    end
    surface.moveStatus = function(handle) return controlCall(record, "moveStatus", nil, handle, people) end
    surface.stopMove = function(handle) return controlCall(record, "stopMove", false, handle, people) end
end

local function addCompanionControl(companions, record)
    addMoves(companions, record, false)
    companions.order = function(id, name) return controlCall(record, "order", false, id, name) end
    companions.emote = function(id, name) return controlCall(record, "emote", false, id, name) end
    companions.remember = function(id, text) return controlCall(record, "remember", false, id, text) end
end

-- lf.save.data: one save section whose root table never changes identity.
-- Restore refills it: fresh defaults first, then the saved top-level keys.
local saveDataLimits = { entries = 2048, depth = 8 }
local saveDataRules = {
    api_data_entries = "must hold at most 2048 values",
    api_data_depth = "must nest at most 8 tables deep",
    api_data_string = "must use strings of at most 4096 bytes",
}

local function saveData(record, defaults)
    local allowed, reason = Host.registrationAllowed()
    if not allowed then return nil, reason end
    if record.saveSection then return nil, "save_section_taken" end
    if type(defaults) ~= "table" or getmetatable(defaults) ~= nil then
        return fieldFailure(record.id, nil, "save_data_invalid", "defaults", "must be a plain table")
    end
    local checked, problem = Host.copyData(defaults, saveDataLimits)
    if problem then
        return fieldFailure(record.id, nil, "save_data_invalid", "defaults",
            saveDataRules[problem] or "must hold only plain data: tables, strings, finite numbers and booleans")
    end
    local root = {}
    local function refill(saved)
        local fields = {}
        for field in pairs(root) do fields[#fields + 1] = field end
        for _, field in ipairs(fields) do root[field] = nil end
        for field, value in pairs(Host.copyData(checked, saveDataLimits)) do root[field] = value end
        if type(saved) == "table" then
            for field, value in pairs(saved) do root[field] = value end
        end
        return true
    end
    refill(nil)
    record.saveSection = {
        capture = function() return root end,
        restore = refill,
        reset = function() refill(nil) end,
        limits = { entries = saveDataLimits.entries, depth = saveDataLimits.depth },
    }
    return root
end

local function saveHandle(record)
    return {
        data = function(defaults) return saveData(record, defaults) end,
        section = function(definition)
            local allowed, reason = Host.registrationAllowed()
            if not allowed then return false, reason end
            if record.saveSection then return false, "save_section_taken" end
            local function invalid(path, rule)
                return fieldFailure(record.id, false, "save_section_invalid", path, rule)
            end
            if type(definition) ~= "table" or getmetatable(definition) ~= nil then
                return invalid("definition", "must be a plain table")
            end
            local entries, depth = definition.entries, definition.depth
            local capture, restore = definition.capture, definition.restore
            if type(entries) ~= "number" or entries < 1 or entries > 8192 or entries % 1 ~= 0 then
                return invalid("entries", "must be a whole number from 1 to 8192")
            end
            if type(depth) ~= "number" or depth < 0 or depth > 8 or depth % 1 ~= 0 then
                return invalid("depth", "must be a whole number from 0 to 8")
            end
            if type(capture) ~= "function" then return invalid("capture", "must be a function") end
            if type(restore) ~= "function" then return invalid("restore", "must be a function") end
            record.saveSection = { capture = capture, restore = restore, limits = { entries = entries, depth = depth } }
            return true
        end,
    }
end

function Host.startRuntime(scheduler, performance)
    -- Street files load synchronously. Share one lookup during world startup
    -- so an add-on's first search doesn't load the map during play.
    if SC.ApiPlaces and SC.ApiPlaces.warmStreets then
        for owner in pairs(records) do
            if Host.placeOwnerPresent(owner) then pcall(SC.ApiPlaces.warmStreets) break end
        end
    end
    -- Runtime publishes game.ready right after this; every active add-on has
    -- now reached it.
    if Host.save and Host.save.reachReady then
        local okay = pcall(Host.save.reachReady)
        if not okay then log("add-on first-load record unavailable") end
    end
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
    local function refuse(code, path, rule)
        return fieldFailure(record.id, false, code, path, rule)
    end
    if type(definition) ~= "table" or getmetatable(definition) ~= nil then
        return refuse("task_definition_invalid", "definition", "must be a plain table")
    end
    local name, intervalMs, lane, run = definition.name, definition.intervalMs, definition.lane, definition.run
    if not SC.StableValue.isAddonName(name) then
        return refuse("task_name_invalid", "name", "must use the local name format")
    end
    if type(intervalMs) ~= "number" or not (intervalMs >= 250 and intervalMs < math.huge) then
        return refuse("task_interval_invalid", "intervalMs", "must be at least 250 finite milliseconds")
    end
    if lane ~= "normal" and lane ~= "background" then
        return refuse("task_lane_invalid", "lane", "must be normal or background")
    end
    if type(run) ~= "function" then return refuse("task_callback_invalid", "run", "must be a function") end

    if not record.tasks then record.tasks, record.taskNames = {}, {} end
    if record.taskNames[name] then return refuse("task_name_taken", "name", "is already queued") end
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
        durationMs = true, cooldownMs = true, candidate = true, finish = true, priority = true,
    },
    validName = function(name) return SC.StableValue.isAddonName(name) end,
    validTime = function(value, minimum, maximum)
        return type(value) == "number" and value >= minimum and value <= (maximum or 9007199254740991)
            and value == math.floor(value)
    end,
    copyAffinity = function(weights)
        if type(weights) ~= "table" or getmetatable(weights) ~= nil then return nil end
        local copy, positive = {}, false
        local invalid
        for role, weight in pairs(weights) do
            if type(role) ~= "string" then return nil, "affinity" end
            if not publicCatalog.campRoles[role] or type(weight) ~= "number"
                or weight < 0 or weight > 25 or weight ~= weight then
                if not invalid or role < invalid then invalid = role end
            else
                copy[role] = weight
                positive = positive or weight > 0
            end
        end
        if invalid then return nil, "affinity." .. invalid end
        return positive and copy or nil, "affinity"
    end,
}

-- SCDowntime holds each priority level's fixed score.
workDefinition.downtimePriorities = { low = true, normal = true, high = true }

local function registerJob(record, definition)
    local allowed, reason = Host.registrationAllowed()
    if not allowed then return false, reason end
    local function refuse(code, path, rule)
        return fieldFailure(record.id, false, code or "job_definition_invalid", path, rule)
    end
    if type(definition) ~= "table" or getmetatable(definition) ~= nil then
        return refuse(nil, "definition", "must be a plain table")
    end
    local field = unexpectedField(definition, workDefinition.jobFields)
    if field then return refuse(nil, field, "is not a job field") end
    local name = definition.name
    if not workDefinition.validName(name) then
        return refuse("job_name_invalid", "name", "must use the local name format")
    end
    local kind = record.id .. ":" .. name
    if record.jobNames and record.jobNames[kind] then
        return refuse("job_name_taken", "name", "is already queued")
    end
    local translationChecks = {}
    local label, labelReason, labelRule = registrationText(definition.label, 48, "label", translationChecks)
    if not label then return refuse(labelReason, "label", labelRule) end
    local affinity, invalidAffinity = workDefinition.copyAffinity(definition.affinity)
    if not affinity then
        return refuse("job_affinity_invalid", invalidAffinity or "affinity",
            "must use camp roles with weights from 0 to 25 and at least one positive weight")
    end
    local limit = definition.limit
    if not (limit == 1 or limit == 2 or limit == 3) then
        return refuse("job_limit_invalid", "limit", "must be a whole number from 1 to 3")
    end
    if not workDefinition.validTime(definition.intervalMs, 30000) then
        return refuse(nil, "intervalMs", "must be a whole number of at least 30000 milliseconds")
    end
    if definition.retryMs ~= nil and not workDefinition.validTime(definition.retryMs, 30000) then
        return refuse(nil, "retryMs", "must be a whole number of at least 30000 milliseconds")
    end
    if definition.outdoor ~= nil and type(definition.outdoor) ~= "boolean" then
        return refuse(nil, "outdoor", "must be a boolean")
    end
    if type(definition.plan) ~= "function" then return refuse(nil, "plan", "must be a function") end
    if definition.finish ~= nil and type(definition.finish) ~= "function" then
        return refuse(nil, "finish", "must be a function")
    end

    record.jobNames = record.jobNames or {}
    record.jobDefinitions = record.jobDefinitions or {}
    record.jobNames[kind] = true
    record.jobDefinitions[#record.jobDefinitions + 1] = {
        kind = kind, label = label, affinity = affinity, outdoor = definition.outdoor == true,
        intervalMs = definition.intervalMs, limit = limit, retryMs = definition.retryMs,
        plan = definition.plan, finish = definition.finish,
        translationChecks = #translationChecks > 0 and translationChecks or nil,
    }
    return true
end

local function registerDowntime(record, definition)
    local allowed, reason = Host.registrationAllowed()
    if not allowed then return false, reason end
    local function refuse(code, path, rule)
        return fieldFailure(record.id, false, code or "downtime_definition_invalid", path, rule)
    end
    if type(definition) ~= "table" or getmetatable(definition) ~= nil then
        return refuse(nil, "definition", "must be a plain table")
    end
    local field = unexpectedField(definition, workDefinition.downtimeFields)
    if field then return refuse(nil, field, "is not a downtime field") end
    local name = definition.name
    if not workDefinition.validName(name) then
        return refuse("downtime_name_invalid", "name", "must use the local name format")
    end
    local kind = record.id .. ":" .. name
    if record.downtimeNames and record.downtimeNames[kind] then
        return refuse("downtime_name_taken", "name", "is already queued")
    end
    local family, place, pose = definition.family, definition.place, definition.pose
    if type(family) ~= "string" or not publicCatalog.downtimeFamilies[family] then
        return refuse("downtime_family_invalid", "family", "must be a public downtime family")
    end
    if type(pose) ~= "string" or not publicCatalog.workPoses[pose] then
        return refuse("pose_not_found", "pose", "must be a public work pose")
    end
    local allowedPoses = type(place) == "string" and publicCatalog.downtimePlaces[place]
    if not allowedPoses then return refuse(nil, "place", "must be a public downtime place") end
    local translationChecks = {}
    local label, labelReason, labelRule = registrationText(definition.label, 48, "label", translationChecks)
    if not label then return refuse(labelReason, "label", labelRule) end
    if not workDefinition.validTime(definition.durationMs, 1, 1200000) then
        return refuse(nil, "durationMs", "must be a whole number from 1 to 1200000 milliseconds")
    end
    if not workDefinition.validTime(definition.cooldownMs, 0) then
        return refuse(nil, "cooldownMs", "must be a nonnegative whole number of milliseconds")
    end
    if type(definition.candidate) ~= "function" then return refuse(nil, "candidate", "must be a function") end
    if definition.finish ~= nil and type(definition.finish) ~= "function" then
        return refuse(nil, "finish", "must be a function")
    end
    local priority = definition.priority
    if priority ~= nil and not workDefinition.downtimePriorities[priority] then
        return refuse(nil, "priority", "must be low, normal or high")
    end
    if not allowedPoses[pose] then
        return refuse("pose_unavailable", "pose", "must be available at place " .. place)
    end
    record.downtimeNames = record.downtimeNames or {}
    record.downtimeDefinitions = record.downtimeDefinitions or {}
    record.downtimeNames[kind] = true
    record.downtimeDefinitions[#record.downtimeDefinitions + 1] = {
        kind = kind, label = label, family = family, place = place, pose = pose,
        durationMs = definition.durationMs, cooldownMs = definition.cooldownMs,
        candidate = definition.candidate, finish = definition.finish, priority = priority,
        translationChecks = #translationChecks > 0 and translationChecks or nil,
    }
    return true
end

local searchFields = { name = true, label = true, items = true, roomContains = true,
    storage = true, maxQuantity = true }

local function registerSupply(record, definition)
    local allowed, reason = Host.registrationAllowed()
    if not allowed then return false, reason end
    local function refuse(code, path, rule)
        return fieldFailure(record.id, false, code or "supply_definition_invalid", path, rule)
    end
    if type(definition) ~= "table" or getmetatable(definition) ~= nil then
        return refuse(nil, "definition", "must be a plain table")
    end
    local field = unexpectedField(definition, searchFields)
    if field then return refuse(nil, field, "is not a supply field") end
    local name = definition.name
    if not workDefinition.validName(name) then
        return refuse(nil, "name", "must use the local name format")
    end
    local translationChecks = {}
    local label, labelReason, labelRule = registrationText(definition.label, 48, "label", translationChecks)
    if not label then return refuse(labelReason, "label", labelRule) end
    local id = record.id .. ":" .. name
    if record.tripSearchIds and record.tripSearchIds[id] then
        return refuse("supply_name_taken", "name", "is already queued")
    end
    local schema = SC.SearchDefinition
    if record.tripSearches and #record.tripSearches >= schema.maxAdded then
        return false, "supply_limit_reached"
    end
    local entry, why, path, rule = schema.copyOptions {
        id = id, label = label, items = definition.items, roomContains = definition.roomContains,
        storage = definition.storage, maxQuantity = definition.maxQuantity,
    }
    if not entry then return refuse(why, path, rule) end
    record.tripSearches = record.tripSearches or {}
    record.tripSearchIds = record.tripSearchIds or {}
    entry.translationChecks = #translationChecks > 0 and translationChecks or nil
    record.tripSearches[#record.tripSearches + 1] = entry
    record.tripSearchIds[id] = true
    return true
end

local function registerFolk(record, definition)
    local allowed, reason = Host.registrationAllowed()
    if not allowed then return false, reason end
    local translationChecks = {}
    local entry, why, path, rule = SC.FolkDefinition.copy(definition, record.id, function(value, maximumBytes, field)
        return registrationText(value, maximumBytes, field, translationChecks)
    end)
    if not entry then return fieldFailure(record.id, false, why or "folk_definition_invalid", path, rule) end
    if record.folkIds and record.folkIds[entry.id] then
        return fieldFailure(record.id, false, "folk_name_taken", "name", "is already queued")
    end
    if record.folkDefinitions and #record.folkDefinitions >= SC.FolkDefinition.maxAdded then
        return false, "folk_limit_reached"
    end
    record.folkDefinitions = record.folkDefinitions or {}
    record.folkIds = record.folkIds or {}
    entry.translationChecks = #translationChecks > 0 and translationChecks or nil
    record.folkDefinitions[#record.folkDefinitions + 1] = entry
    record.folkIds[entry.id] = true
    return true
end

-- lf.groups.define: an add-on household (0.27.469) or bandit camp
-- (0.27.470), bound at seal (SCAddonGroups) and made once per world.
local function registerGroup(record, definition)
    local allowed, reason = Host.registrationAllowed()
    if not allowed then return false, reason end
    local translationChecks = {}
    local schema = SC.GroupDefinition
    local entry, why, path, rule = schema.copy(definition, record.id, function(value, maximumBytes, field)
        return registrationText(value, maximumBytes, field, translationChecks)
    end)
    if not entry then return fieldFailure(record.id, false, why or "group_definition_invalid", path, rule) end
    if record.groupIds and record.groupIds[entry.id] then
        return fieldFailure(record.id, false, "group_name_taken", "name", "is already queued")
    end
    if record.groupDefinitions and #record.groupDefinitions >= schema.maxAdded
        or groupTotal >= schema.maxTotal then
        return false, "group_limit_reached"
    end
    record.groupDefinitions = record.groupDefinitions or {}
    record.groupIds = record.groupIds or {}
    entry.translationChecks = #translationChecks > 0 and translationChecks or nil
    record.groupDefinitions[#record.groupDefinitions + 1] = entry
    record.groupIds[entry.id] = true
    groupTotal = groupTotal + 1
    return true
end

function API.addon(definition)
    if sealed or collectionClosed then return nil, "api_sealed" end
    if type(definition) ~= "table" or getmetatable(definition) ~= nil then
        return fieldFailure("add-on", nil, "addon_definition_invalid", "definition", "must be a plain table")
    end
    local id, name, addOnVersion, required = definition.id, definition.name, definition.version, definition.api
    if not validId(id) then
        return fieldFailure("add-on", nil, "addon_id_invalid", "id", "must use the add-on ID format")
    end
    if records[id] or id == Host.STORY_OWNER then
        return fieldFailure(id, nil, "addon_id_taken", "id", "is already registered")
    end
    local translationChecks = {}
    local displayName, nameReason, nameRule = registrationText(name, 96, "name", translationChecks)
    if not displayName then return fieldFailure(id, nil, nameReason or "addon_name_invalid", "name", nameRule) end
    if not validText(addOnVersion, 32) then
        return fieldFailure(id, nil, "addon_version_invalid", "version", "must be nonblank text of at most 32 units")
    end
    if not apiVersion(required) then
        return fieldFailure(id, nil, "addon_api_invalid", "api", "must use a major.minor version")
    end
    if not registrationSupports(required) then
        local reason = "needs API " .. required .. "; this Living Fellows provides " .. version
        local key = id .. ":" .. required
        if not versionNotices[key] then
            versionNotices[key] = true
            log(id .. " " .. addOnVersion .. ": " .. reason)
        end
        refuseAddon({ id = id, name = displayName, version = addOnVersion, api = required }, true)
        return nil, "api_version_unsupported", "api"
    end

    local record = {
        id = id, name = displayName, version = addOnVersion, api = required,
        errors = {}, lastErrorLog = {}, disabled = {},
        translationChecks = #translationChecks > 0 and translationChecks or nil,
    }
    records[id] = record
    Host.refusedAddons[id] = nil
    hasAddons = true
    local handle = {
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
        supplies = { define = function(specification) return registerSupply(record, specification) end },
        folk = { define = function(specification) return registerFolk(record, specification) end },
    }
    handle.inventory = inventoryHandle(record)
    handle.timers = timersHandle(record)
    handle.places = placesHandle(record)
    handle.quests = questHandle(record)
    handle.notes = {
        define = function(value)
            if not SC.ApiNotes then require "SCApiNotes" end
            return SC.ApiNotes.define(record, value)
        end,
        create = function(name)
            if not SC.ApiNotes then require "SCApiNotes" end
            return SC.ApiNotes.call(record, "createKey", name)
        end,
        readAt = function(name)
            if not SC.ApiNotes then require "SCApiNotes" end
            return SC.ApiNotes.call(record, "readAt", name)
        end,
    }
    handle.dialogue = dialogueHandle(record)
    handle.player = playerHandle(record)
    handle.folk.get = function(name) return folkGet(record, name) end
    handle.folk.setStage = function(name, stage)
        if SC.ApiFolk then return SC.ApiFolk.setStage(record, name, stage) end
        return false, "api_unavailable"
    end
    handle.folk.leave = function(name)
        if SC.ApiFolk then return SC.ApiFolk.leave(record, name) end
        return false, "api_unavailable"
    end
    handle.groups = {
        define = function(specification) return registerGroup(record, specification) end,
        get = function(name) return groupGet(record, name) end,
        invite = function(name, hours)
            if SC.ApiGroups then return SC.ApiGroups.invite(record, name, hours) end
            return false, "api_unavailable"
        end,
        checkSite = function(definition, place)
            if SC.ApiGroups then return SC.ApiGroups.checkSite(record, definition, place) end
            return nil, "api_unavailable"
        end,
        place = function(name, id)
            if SC.ApiGroups then return SC.ApiGroups.place(record, name, id) end
            return false, "api_unavailable"
        end,
        setStanding = function(name, standing, options)
            if SC.ApiGroups then return SC.ApiGroups.setStanding(record, name, standing, options) end
            return false, "api_unavailable"
        end,
    }
    addCompanionControl(handle.companions, record)
    if not SC.ApiNpcDefinitions then require "SCApiNpcDefinitions" end
    SC.ApiNpcDefinitions.install(handle, record)
    if not SC.ApiScenarioDefinitions then require "SCApiScenarioDefinitions" end
    SC.ApiScenarioDefinitions.install(handle, record)
    if not SC.ApiPersonDefinitions13 then require "SCApiPersonDefinitions13" end
    if not SC.ApiWorkDefinitions then require "SCApiWorkDefinitions" end
    SC.ApiPersonDefinitions13.install(handle, record)
    SC.ApiWorkDefinitions.install(handle, record)
    addEscorts(handle.people, record)
    addMoves(handle.people, record, true)
    Definitions.install(record, handle)
    return handle
end

function Host.registrationAllowed()
    if sealed or collectionClosed then return false, "api_sealed" end
    return true
end

function Host.hasAddons()
    return hasAddons
end

-- Setup runs before the seal. Return only copied display rows, in the
-- same owner and declaration order used for binding the stories later.
function Host.previewScenarios(maximum)
    local rows = {}
    for _, id in ipairs(sortedIds()) do
        local record = records[id]
        if not Host.disabledReason(record, "scenarios") then
            for _, entry in ipairs(record.scenarioDefinitions or {}) do
                local row = SC.ApiScenarioDefinitions.preview(entry)
                if row then
                    rows[#rows + 1] = row
                    if #rows == maximum then return rows end
                end
            end
        end
    end
    return rows
end

-- LF's own story starts. No add-on can register under this name.
Host.STORY_OWNER = "living-fellows"

function Host.peopleOwnerPresent(owner)
    if not sealed then return nil end
    if owner == Host.STORY_OWNER then return true end
    local record = records[owner]
    return record ~= nil and not record.disabled.all
end

function Host.placeOwnerPresent(owner)
    local record = records[owner]
    return record ~= nil and Host.isActive(record)
        and not Host.disabledReason(record, "places")
end

-- Only the API's binders use these private records.
function Host.ordered()
    return ordered
end

function Host.bindAtSeal(surface, callback)
    local binder = { surface = surface, callback = callback }
    -- Resolve all conversations before validating members' dialogue names.
    if surface == "dialogue" then
        for index, current in ipairs(sealBinders) do
            if current.surface == "groups" then
                table.insert(sealBinders, index, binder)
                return
            end
        end
    end
    sealBinders[#sealBinders + 1] = binder
end

function Host.onDisable(surface, callback)
    disableHooks[#disableHooks + 1] = { surface = surface, callback = callback }
end

function Host.disabledReason(record, surface)
    return record.disabled.all or record.disabled[surface]
        or (Definitions.workKind(surface) and record.disabled.workDefinitions) or nil
end

function Host.disable(record, surface, reason)
    if Host.disabledReason(record, surface) then return end
    record.disabled[surface] = reason
    log(record.id .. " " .. record.version .. ": " .. surface .. " disabled (" .. reason .. ")")
    for _, hook in ipairs(disableHooks) do
        if surface == "all" or surface == hook.surface then pcall(hook.callback, record, reason) end
    end
end

-- SCApiHealth counts and times every callback and names the failed line.
local meter

function Host.bindMeter(value)
    meter = value
end

local function callbackResult(record, surface, name, once, startedAt, callback, okay, ...)
    if meter then meter.finish(record, surface, name, startedAt, okay) end
    if okay then return true, ... end
    local failure, trace = ...
    local current = clockMs()
    local key = surface .. ":" .. name
    local last = record.lastErrorLog[key]
    if last == nil or not once and current - last >= 60000 then
        local detail = type(failure) == "string" and string.sub(failure, 1, 512) or type(failure)
        detail = string.gsub(detail, "%c", " ")
        record.lastErrorLog[key] = current
        log(record.id .. " " .. record.version .. ": " .. name .. " failed (" .. detail .. ")"
            .. (meter and meter.place(trace, callback) or ""))
    end
    local count = (record.errors[surface] or 0) + 1
    record.errors[surface] = count
    if count >= 5 then Host.disable(record, surface, "callback_errors") end
    return false, "addon_callback_failed"
end

function Host.guard(record, surface, name, callback, ...)
    local disabled = Host.disabledReason(record, surface)
    if disabled then return false, disabled end
    return callbackResult(record, surface, name, false, meter and meter.clock(), callback, pcall(callback, ...))
end

function Host.rejectCallback(record, surface, name, detail)
    return callbackResult(record, surface, name, false, nil, nil, false, detail)
end

function Host.guardOnce(record, surface, name, callback, ...)
    local disabled = Host.disabledReason(record, surface)
    if disabled then return false, disabled end
    return callbackResult(record, surface, name, true, meter and meter.clock(), callback, pcall(callback, ...))
end

local addSearchCategory

function Host.bindSearch(add)
    addSearchCategory = add
end

Host.bindAtSeal("trips", function(record)
    local definitions = record.tripSearches
    if not definitions then return true end
    if type(addSearchCategory) ~= "function" then return false end
    for _, entry in ipairs(definitions) do
        local accepted, reason, path = addSearchCategory(entry)
        Definitions.report(record, entry, accepted == true, accepted ~= true and
            (reason or "supply_definition_invalid") or nil, path)
    end
    return true
end)

local addFolk

function Host.bindFolk(add)
    addFolk = add
end

Host.bindAtSeal("folk", function(record)
    local definitions = record.folkDefinitions
    if not definitions then return true end
    if type(addFolk) ~= "function" then return false end
    for _, entry in ipairs(definitions) do
        local accepted, reason, path, rule = addFolk(record, entry)
        if accepted ~= true then
            reason = reason or "folk_definition_invalid"
            -- A field only Living Fellows' loaded game data can check, such
            -- as identity.background, names its path.
            if path then fieldFailure(entry.id, false, reason, path, rule or "is not supported") end
        end
        Definitions.report(record, entry, accepted == true, reason, path)
    end
    return true
end)

local addGroup

function Host.bindGroups(add)
    addGroup = add
end

-- A group's checks that need the game's loaded data (item scripts,
-- backgrounds, appearance values) run here, as for Folk.
Host.bindAtSeal("groups", function(record)
    local definitions = record.groupDefinitions
    if not definitions then return true end
    if type(addGroup) ~= "function" then return false end
    for _, entry in ipairs(definitions) do
        local accepted, reason, path, rule = addGroup(record, entry)
        if accepted ~= true then
            reason = reason or "group_definition_invalid"
            if path then fieldFailure(entry.id, false, reason, path, rule or "is not supported") end
        end
        Definitions.report(record, entry, accepted == true, reason, path)
    end
    return true
end)

local function validateQueuedDefinition(record, definition)
    local checks = definition.translationChecks
    if not checks then return true end
    definition.translationChecks = nil
    local owner = definition.id or definition.kind or (record.id .. " " .. definition.topic)
    return checkQueuedText(owner, checks)
end

local function validateQueuedVoice(record, request)
    if not request.translationChecks then return true end
    local checked, reason, path = validateQueuedDefinition(record, request)
    if not checked then return false, reason, path end
    local contract = request.kind == "extend" and publicCatalog.topics[request.topic] or nil
    local count, reason, path, rule = inspectVoiceSpecification(request.lines, contract)
    if not count then return fieldFailure(record.id, false, reason, path, rule .. " (" .. reason .. ")") end
    request.lines.registers, request.lines.personalityMoods = request.lines.personalityMoods, nil
    return true
end

local function filterQueued(definitions, record, validate)
    if not definitions then return end
    local kept = 0
    for index = 1, #definitions do
        local definition = definitions[index]
        local accepted, reason, path = validate(record, definition)
        if accepted then
            kept = kept + 1
            definitions[kept] = definition
        else
            Definitions.report(record, definition, false, reason, path)
        end
    end
    for index = #definitions, kept + 1, -1 do definitions[index] = nil end
    if kept > 0 then return definitions end
end

local function bindRecord(record)
    record.jobDefinitions = filterQueued(record.jobDefinitions, record, validateQueuedDefinition)
    record.downtimeDefinitions = filterQueued(record.downtimeDefinitions, record, validateQueuedDefinition)
    record.tripSearches = filterQueued(record.tripSearches, record, validateQueuedDefinition)
    record.folkDefinitions = filterQueued(record.folkDefinitions, record, validateQueuedDefinition)
    record.groupDefinitions = filterQueued(record.groupDefinitions, record, validateQueuedDefinition)
    record.scenarioDefinitions = filterQueued(record.scenarioDefinitions, record, validateQueuedDefinition)
    if record.voicePending and not filterQueued(record.voicePending.requests, record, validateQueuedVoice) then
        record.voicePending = nil
    end
    record.bound = true
    if record.noteDefinitions then
        local okay, accepted = pcall(function() return SC.ApiNotes and SC.ApiNotes.bind(record) end)
        if not okay or accepted ~= true then Host.disable(record, "notes", "bind_failed") end
    end
    local summary = { lines = 0, listeners = 0 }
    for _, binder in ipairs(sealBinders) do
        local okay, accepted = pcall(binder.callback, record, summary)
        if not okay or accepted == false then Host.disable(record, binder.surface, "bind_failed") end
    end
    record.boundJobs, record.boundActivities = summary.jobs, summary.activities
    return summary.lines, summary.listeners
end

function Host.seal()
    if sealed then return false, "api_sealed" end
    sealed = true
    if not Host.hasAddons() then return true end

    local multiplayer = engineFlag(isClient) or engineFlag(isServer)
    for _, id in ipairs(sortedIds()) do
        local record = records[id]
        local checks = record.translationChecks
        record.translationChecks = nil
        if not multiplayer and checks and not checkQueuedText(id, checks) then
            records[id] = nil
            record.definitionUnavailable = "addon_disabled"
            refuseAddon(record)
        else
            ordered[#ordered + 1] = record
        end
        local lines, listeners = 0, 0
        if multiplayer then
            record.definitionUnavailable = "multiplayer_unsupported"
        elseif records[id] then
            lines, listeners = bindRecord(record)
        end
        record.definitionLedger.pending = nil
        local summary = id .. " " .. record.version .. ": " .. lines .. (lines == 1 and " line, " or " lines, ")
            .. listeners .. (listeners == 1 and " listener" or " listeners")
        local definitions, issues = Definitions.summary(record)
        summary = summary .. ", " .. definitions
        local refused, disabled = {}, {}
        for _, issue in ipairs(issues) do
            local list = issue.state == "refused" and refused or disabled
            list[#list + 1] = issue.text
        end
        if #refused > 0 then summary = summary .. ", refused: " .. table.concat(refused, ", ") end
        if #disabled > 0 then summary = summary .. ", disabled: " .. table.concat(disabled, ", ") end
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
