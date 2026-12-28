-- SPDX-License-Identifier: MIT
-- Seal-time note definitions and the world-scoped runtime calls.
local SC = LivingFellows
local Host = SC.ApiHost
local Api = {}
SC.ApiNotes = Api

local fields = { name = true, title = true, text = true, look = true, item = true }

function Api.copy(host, value)
    local function fail(code, path, rule)
        return nil, code or "note_invalid", path, rule
    end
    if type(value) ~= "table" or getmetatable(value) ~= nil then
        return fail(nil, "definition", "must be a plain table")
    end
    local field = host.unexpectedField(value, fields)
    if field then return fail(nil, field, "is not a note field") end
    if not SC.StableValue.isAddonName(value.name) then
        return fail(nil, "name", "must use the add-on Name format")
    end
    local look = value.look
    if look ~= nil and look ~= "handwritten" and look ~= "typed" then
        return fail(nil, "look", "must be handwritten or typed")
    end
    local item = value.item
    if item ~= nil and not SC.FolkDefinition.copyItemType(item, "item") then
        return fail(nil, "item", "must be an exact item type")
    end
    local checks = {}
    local title, why, rule = host.registrationText(value.title, 80, "title", checks)
    if not title then return fail(why, "title", rule) end
    local body
    body, why, rule = host.registrationText(value.text, 3000, "text", checks, true)
    if not body then return fail(why, "text", rule) end

    return { name = value.name, title = title, text = body, look = look or "handwritten",
        item = item or "Base.Note", translationChecks = #checks > 0 and checks or nil }
end

function Api.define(record, value)
    local allowed, reason = Host.registrationAllowed()
    if not allowed then return false, reason end
    local function fail(code, path, rule)
        return Host.fieldFailure(record.id, false, code, path, rule)
    end
    local copy, failure, path, rule = Api.copy(Host, value)
    if not copy then return fail(failure, path, rule) end
    local entries = record.noteDefinitions or {}
    for _, entry in ipairs(entries) do
        if entry.name == copy.name then return fail("note_taken", "name", "is already defined") end
    end
    if #entries >= 64 then return fail("note_limit_reached", "name", "allows up to 64 notes per add-on") end
    entries[#entries + 1] = copy
    record.noteDefinitions = entries
    return true
end

function Api.bind(record)
    if not SC.Notes then return false end
    for _, entry in ipairs(record.noteDefinitions or {}) do
        local accepted, reason, path = Host.checkQueuedText(record.id, entry.translationChecks or {})
        if accepted then
            local rule
            accepted, reason, path, rule = SC.Notes.define(record.id, entry)
            if path then Host.fieldFailure(record.id, false, reason, path, rule) end
        end
        Host.reportDefinition(record, entry, accepted, not accepted and (reason or "note_invalid") or nil, path)
    end
    return true
end

function Api.bindHost()
    SC.Notes.bindHost(function(key) return Host.save.field("noteRead:" .. key) end)
end

function Api.call(record, method, name)
    if Host.disabledReason(record, "notes") or record.definitionUnavailable then return nil, "api_unavailable" end
    if not SC.Notes and record.bound then return nil, "api_unavailable" end
    local key = SC.Notes and SC.Notes.reference(record.id, name)
    if method == "createKey" then
        if key then return SC.Notes.createKey(key) end
        for _, entry in ipairs(record.noteDefinitions or {}) do
            if entry.name == name then return nil, "note_not_ready" end
        end
    elseif key then
        return SC.Notes.readAt(key)
    end
    return nil, "note_not_found"
end

return Api
