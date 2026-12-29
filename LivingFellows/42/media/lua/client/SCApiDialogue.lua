-- SPDX-License-Identifier: MIT
-- lf.dialogue: conversations defined at file load
-- (SCApiDialogueDefinitions) and run by SCAddonDialogue.
local SC = LivingFellows
local Host = SC.ApiHost
local Api = {}
SC.ApiDialogue = Api

local function active(record)
    return Host.isActive(record) and not Host.disabledReason(record, "dialogue")
end

-- The add-on's checks and choice code run in its guard: five errors
-- disable its conversations, and the one open closes.
local function hooks(record)
    return {
        maxValues = SC.ApiDialogueDefinitions.limits().maxValues,
        enabled = function() return active(record) end,
        values = function(callback, id) return Host.guard(record, "dialogue", "values", callback, id) end,
        available = function(callback, id) return Host.guard(record, "dialogue", "available", callback, id) end,
        run = function(callback, id) return Host.guard(record, "dialogue", "run", callback, id) end,
        invalid = function(name, path, reason, field)
            Host.fieldFailure(record.id .. ":" .. name, false, reason, path, reason .. " (" .. field .. ")")
        end,
        closed = function(id, name, reason)
            if SC.Lifecycle then SC.Lifecycle.publishDialogueClosed(record.id, id, name, reason) end
        end,
    }
end

Host.bindAtSeal("dialogue", function(record)
    local dialogue = SC.AddonDialogue
    for _, definition in ipairs(record.dialogueDefinitions or {}) do
        local bound, reason, path, rule
        if dialogue then
            bound, reason, path, rule = dialogue.bind(record.id, definition, hooks(record))
        else
            reason, path, rule = "api_unavailable", "definition", "conversations are unavailable"
        end
        -- A topic that cannot bind (one too many, an untranslated label)
        -- leaves the conversation itself bound.
        local conversationBound = bound
        if bound and definition.topic then
            bound, reason, path, rule = dialogue.bindTopic(record.id, definition.name, record.name)
        end
        if not bound then
            path = path or "definition"
            Host.fieldFailure(record.id .. ":" .. definition.name, false, reason,
                path, (rule or "could not bind") .. " (" .. reason .. ")")
        end
        Host.reportDefinition(record, definition, conversationBound, reason, path)
    end
    return true
end)

function Api.open(record, id, name, options)
    local dialogue = SC.AddonDialogue
    if not active(record) or not dialogue then return false, "api_unavailable" end
    local opened, reason, field = dialogue.open(record.id, id, name, options)
    return opened == true, reason, field
end

-- For LF's own menus (Folk choices): why it cannot open now, or nil.
function Api.readiness(record, id, name)
    local dialogue = SC.AddonDialogue
    if not active(record) or not dialogue then return "api_unavailable" end
    return dialogue.readiness(record.id, id, name)
end

-- A route stop's or an escort end's line or conversation (Q5c2): the line
-- is plain text and needs no guard; a conversation needs the add-on's
-- conversations to be active.
function Api.atStop(owner, id, line, name)
    local dialogue = SC.AddonDialogue
    if not dialogue then return "skipped", "api_unavailable" end
    if name ~= nil then
        local record
        for _, candidate in ipairs(Host.ordered()) do
            if candidate.id == owner then record = candidate break end
        end
        if not record or not active(record) then return "skipped", "api_unavailable" end
    end
    return dialogue.atStop(owner, id, line, name)
end

Host.onDisable("dialogue", function(record)
    if SC.AddonDialogue then SC.AddonDialogue.dropOwner(record.id) end
end)

return Api
