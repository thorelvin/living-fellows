-- SPDX-License-Identifier: MIT
-- lf.dialogue.define: author-time checks for a small branching
-- conversation. A definition is copied whole at file load; its translation
-- keys are checked again against the English catalog when it binds at seal.
-- Since 0.27.461 a conversation may offer itself as a topic: in a companion's
-- Talk tab under one of LF's three topics, and in the right-click menu of the
-- add-on's own strangers and Folk.
LivingFellows = LivingFellows or {}
local SC = LivingFellows
local Definitions = {}
SC.ApiDialogueDefinitions = Definitions

local LIMIT, NODES, CHOICES, LINES, TEXT_BYTES = 16, 32, 8, 4, 189
local TOPICS, LABEL_BYTES, VALUES = 4, 48, 32
local definitionFields = { name = true, start = true, nodes = true, topic = true, values = true }
local topicFields = { label = true, under = true, available = true }
local UNDER = { check_in = true, get_to_know = true, support = true }
local nodeFields = { text = true, choices = true }
local choiceFields = { label = true, next = true, close = true, available = true, run = true }

function Definitions.limits()
    return { maxNodes = NODES, maxChoices = CHOICES, maxLines = LINES,
        maxTopicLabelBytes = LABEL_BYTES, maxTextBytes = TEXT_BYTES, maxValues = VALUES }
end

local function plain(value)
    return type(value) == "table" and getmetatable(value) == nil
end

-- A list with entries 1..n and nothing else.
local function sequence(value)
    if not plain(value) then return nil end
    local count = 0
    for key in pairs(value) do
        if type(key) ~= "number" or key < 1 or key % 1 ~= 0 then return nil end
        count = count + 1
    end
    for index = 1, count do
        if value[index] == nil then return nil end
    end
    return count
end

local function copyText(host, value, path, bytes)
    -- Plain text and translation keys; a key is checked again at seal.
    local text, reason, rule = host.registrationText(value, bytes or TEXT_BYTES, path, {})
    if not text then return nil, reason or "dialogue_invalid", path, rule end
    return text
end

-- One Text line or a list of one to four.
local function copyLines(host, value, path)
    local count = sequence(value)
    if not count then
        local line, reason, failedPath, rule = copyText(host, value, path)
        if not line then return nil, reason, failedPath, rule end
        return { line }
    end
    if count < 1 or count > LINES then return nil, "dialogue_invalid", path, "must be one line or a list of 1 to 4 lines" end
    local lines = {}
    for index = 1, count do
        local line, reason, failedPath, rule = copyText(host, value[index], path .. "[" .. index .. "]")
        if not line then return nil, reason, failedPath, rule end
        lines[index] = line
    end
    return lines
end

local function copyChoice(host, value, path, nodes)
    if not plain(value) then return nil, "dialogue_invalid", path, "must be a plain table" end
    local field = host.unexpectedField(value, choiceFields)
    if field then return nil, "dialogue_invalid", path .. "." .. field, "is not a choice field" end
    local label, reason, failedPath, rule = copyText(host, value.label, path .. ".label")
    if not label then return nil, reason, failedPath, rule end
    if value.close ~= nil and value.close ~= true then
        return nil, "dialogue_invalid", path .. ".close", "must be true when present"
    end
    if (value.next ~= nil) == (value.close == true) then
        return nil, "dialogue_invalid", path, "must have either next or close = true"
    end
    if value.next ~= nil and (type(value.next) ~= "string" or not plain(nodes[value.next])) then
        return nil, "dialogue_invalid", path .. ".next", "must name a node of this conversation"
    end
    for _, callback in ipairs({ "available", "run" }) do
        if value[callback] ~= nil and type(value[callback]) ~= "function" then
            return nil, "dialogue_invalid", path .. "." .. callback, "must be a function"
        end
    end
    return { label = label, next = value.next, close = value.close == true or nil,
        available = value.available, run = value.run }
end

local function copyNode(host, value, path, nodes)
    if not plain(value) then return nil, "dialogue_invalid", path, "must be a plain table" end
    local field = host.unexpectedField(value, nodeFields)
    if field then return nil, "dialogue_invalid", path .. "." .. field, "is not a node field" end
    local text, reason, failedPath, rule = copyLines(host, value.text, path .. ".text")
    if not text then return nil, reason, failedPath, rule end
    local count = sequence(value.choices)
    if not count or count < 1 or count > CHOICES then
        return nil, "dialogue_invalid", path .. ".choices", "must be a list of 1 to 8 choices"
    end
    local choices = {}
    for index = 1, count do
        local choice
        choice, reason, failedPath, rule = copyChoice(host, value.choices[index],
            path .. ".choices[" .. index .. "]", nodes)
        if not choice then return nil, reason, failedPath, rule end
        choices[index] = choice
    end
    return { text = text, choices = choices }
end

-- The Talk topic: a label, one of LF's three topics, an optional check.
local function copyTopic(host, value)
    if not plain(value) then return nil, "dialogue_invalid", "topic", "must be a plain table" end
    local field = host.unexpectedField(value, topicFields)
    if field then return nil, "dialogue_invalid", "topic." .. field, "is not a topic field" end
    local label, reason, path, rule = copyText(host, value.label, "topic.label", LABEL_BYTES)
    if not label then return nil, reason, path, rule end
    if not UNDER[value.under] then
        return nil, "dialogue_invalid", "topic.under", "must be check_in, get_to_know or support"
    end
    if value.available ~= nil and type(value.available) ~= "function" then
        return nil, "dialogue_invalid", "topic.available", "must be a function"
    end
    return { label = label, under = value.under, available = value.available }
end

-- Returns a defensive copy, or nil, reason, field path, rule.
function Definitions.copy(host, value)
    if not plain(value) then return nil, "dialogue_invalid", "definition", "must be a plain table" end
    local field = host.unexpectedField(value, definitionFields)
    if field then return nil, "dialogue_invalid", field, "is not a dialogue field" end
    if not SC.StableValue.isAddonName(value.name) then
        return nil, "dialogue_invalid", "name", "must use the add-on Name format"
    end
    if not plain(value.nodes) then return nil, "dialogue_invalid", "nodes", "must be a plain table of nodes" end
    local keys = {}
    for key in pairs(value.nodes) do
        if not SC.StableValue.isAddonName(key) then
            return nil, "dialogue_invalid", "nodes", "must use add-on Name format node IDs"
        end
        keys[#keys + 1] = key
    end
    if #keys < 1 or #keys > NODES then return nil, "dialogue_invalid", "nodes", "must hold 1 to 32 nodes" end
    table.sort(keys)
    local nodes = {}
    for _, key in ipairs(keys) do
        local node, reason, path, rule = copyNode(host, value.nodes[key], "nodes." .. key, value.nodes)
        if not node then return nil, reason, path, rule end
        nodes[key] = node
    end
    if type(value.start) ~= "string" or not nodes[value.start] then
        return nil, "dialogue_invalid", "start", "must name a node of this conversation"
    end
    local topic
    if value.topic ~= nil then
        local reason, path, rule
        topic, reason, path, rule = copyTopic(host, value.topic)
        if not topic then return nil, reason, path, rule end
    end
    if value.values ~= nil and type(value.values) ~= "function" then
        return nil, "dialogue_invalid", "values", "must be a function"
    end
    return { name = value.name, start = value.start, nodes = nodes, topic = topic, values = value.values }
end

function Definitions.define(record, value)
    local host = SC.ApiHost
    local open, reason = host.registrationAllowed()
    if not open then return false, reason end
    local copy, failure, path, rule = Definitions.copy(host, value)
    if not copy then return host.fieldFailure(record.id, false, failure, path, rule) end
    local entries = record.dialogueDefinitions
    for _, entry in ipairs(entries or {}) do
        if entry.name == copy.name then
            return host.fieldFailure(record.id, false, "dialogue_taken", "name", "is already registered")
        end
    end
    if entries and #entries >= LIMIT then
        return host.fieldFailure(record.id, false, "dialogue_limit_reached", "name", "allows up to 16 per add-on")
    end
    if copy.topic then
        local topics = 0
        for _, entry in ipairs(entries or {}) do
            if entry.topic then topics = topics + 1 end
        end
        if topics >= TOPICS then
            return host.fieldFailure(record.id, false, "dialogue_limit_reached", "topic", "allows up to 4 topics per add-on")
        end
    end
    if not entries then
        entries = {}
        record.dialogueDefinitions = entries
    end
    entries[#entries + 1] = copy
    return true
end

return Definitions
