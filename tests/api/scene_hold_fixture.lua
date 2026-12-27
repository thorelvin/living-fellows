-- SPDX-License-Identifier: MIT
-- For examples that play a scene around a small Positioning stand-in: people
-- stop at once and are let go when the scene ends. The real hold is tested in
-- api_story_scenes_harness.lua. Returns the people held right now.
local SC = LivingFellows

function LFTestSceneHold()
    local positioning, holds = SC.Positioning or {}, {}
    SC.Positioning = positioning
    local active, begin, cancel = positioning.activeConversation, positioning.beginConversation,
        positioning.cancelConversation
    positioning.activeConversation = function(actor)
        return holds[actor] or active and active(actor) or nil
    end
    positioning.beginConversation = function(actor, partner, options)
        if type(options) ~= "table" or options.stay ~= true then return begin(actor, partner, options) end
        holds[actor] = { action = options.action, partner = partner, stay = true, settled = true }
        return true
    end
    positioning.holdConversation = function(actor, action)
        return holds[actor] ~= nil and holds[actor].action == action
    end
    positioning.turnConversation = function(actor, action, partner)
        if holds[actor] and holds[actor].action == action then holds[actor].partner = partner end
        return true
    end
    positioning.cancelConversation = function(actor, reason)
        if holds[actor] then
            holds[actor] = nil
            return true
        end
        return cancel and cancel(actor, reason) or false
    end
    return holds
end
