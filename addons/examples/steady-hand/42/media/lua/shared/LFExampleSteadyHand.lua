-- SPDX-License-Identifier: MIT
-- Lets you offer an injured companion a lift or an arm, and walk a few steps
-- together. Shows offers, menu choices that come and go, and the ground menu.
local API = require "LivingFellowsAPI"
if not API or not API.supports("1.0") then return end
local lf = API.addon { id = "example.steady", name = "A Steady Hand", version = "1.0.0", api = "1.0" }
-- Checking the function itself is a safe way to ask if it exists.
if not lf or not lf.people.rescueStatus then return end

-- An offer is a question. The player still chooses whether to help.
local selected
local function offer(id, action, goal)
    local offered
    if action == "carry" then offered = lf.people.carry(id)
    elseif action == "assist" then offered = lf.people.assist(id)
    elseif action == "walkWith" then offered = lf.people.walkWith(id, goal)
    elseif action == "rest" then offered = lf.people.setDown(id) end
    -- A refusal is normal: no room, danger, or a person who just moved. Tell the
    -- player in plain words.
    if offered then
        selected = id
    else
        lf.player.think("Better wait. We need room to do this safely.")
    end
    return offered
end

-- Three choices that differ only in name and permission, so one helper makes
-- them. The permissions come from Living Fellows: show the choice only then.
local function choice(action, label, permission)
    assert(lf.interactions.define {
        name = action, label = label,
        available = function(id)
            local status = lf.people.rescueStatus(id)
            return status ~= nil and status[permission] == true
        end,
        run = function(id) return offer(id, action) end,
    })
end

choice("carry", "Offer a lift", "canCarry")
choice("assist", "Offer an arm", "canAssist")
choice("rest", "Rest here", "canSetDown")

-- "selected" is only for this session. Forget it when a world opens.
assert(lf.events.on("game.ready", function() selected = nil end))
-- What happened comes later, as an event. The player can still say no after an
-- offer went out, so never act as if the walk has begun.
assert(lf.events.on("rescue.changed", function(event)
    if event.id ~= selected then return end
    if event.state == "ready" and event.action == "assist" then
        lf.player.think("A few steps at a time. Find a clear stretch.")
    elseif event.state == "arrived" then
        lf.player.think("Catch your breath. We can stop here.")
    elseif event.state == "released" or event.state == "interrupted" then
        selected = nil
    end
end))

-- You can reach these actions from the ground menu even when the two
-- people overlap. Only a fresh click can ask for another short walk.
local function ground(index, menu, objects, test)
    local id = selected
    -- Only the first local player. Nobody selected means nothing to add.
    if index ~= 0 or not id then return end
    local status = lf.people.rescueStatus(id)
    if not status or not status.canSetDown then return end
    if status.state ~= "help_walk" and status.state ~= "carry" then return end
    -- The game first asks if the menu would have anything in it. Answer that, and
    -- add nothing yet.
    if test then return ISWorldObjectContextMenu.setTest() end
    local person = lf.people.get(id)
    if not person or not person.name then return end
    menu:addOption("Rest here with " .. person.name, id, offer, "rest")
    if status.state ~= "help_walk" or not menu.requestX or not menu.requestY then return end
    local player = getSpecificPlayer(index)
    if not player then return end
    local z = player:getZ()
    -- Turn the place that was clicked on the screen into a square in the world.
    local x = screenToIsoX(index, menu.requestX, menu.requestY, z)
    local y = screenToIsoY(index, menu.requestX, menu.requestY, z)
    if not x or not y then return end
    local goal = { x = math.floor(x), y = math.floor(y), z = math.floor(z) }
    local dx, dy = goal.x - math.floor(player:getX()), goal.y - math.floor(player:getY())
    local distance2 = dx * dx + dy * dy
    -- A few steps only: at least one square away, at most twelve.
    if distance2 < 1 or distance2 > 144 then return end
    menu:addOption("Take a few steps here with " .. person.name, id, offer, "walkWith", goal)
end

if Events and Events.OnFillWorldObjectContextMenu then
    Events.OnFillWorldObjectContextMenu.Add(ground)
end
