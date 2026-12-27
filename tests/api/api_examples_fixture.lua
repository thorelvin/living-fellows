-- SPDX-License-Identifier: MIT
-- Native boundaries for the example groups. The source list loads each shipped
-- add-on between this fixture and the assertions.
local SC = LivingFellows
local Host, Bus = SC.ApiHost, SC.Lifecycle
-- The source runner loads modules from the group list. The API module's
-- require value is what add-ons receive in the game and in the author kit.
function require(name)
    if name == "LivingFellowsAPI" then return SC.API end
    if name == "LastNurseStory" then assert(type(LastNurseStory) == "function") end
    return true
end

local owners = {
    ["api-example-courier"] = "example.courier",
    ["api-example-turnoff"] = "example.turnoff",
    ["api-example-last-nurse"] = "example.last-nurse",
    ["api-example-old-friends"] = "example.old-friends",
}
local F = { owner = assert(owners[SC_TEST_GROUP]), requests = {}, records = {}, modData = {}, loose = 0, bag = 0 }
SCExampleTest = F

local inventory = {}
function inventory:getItemCount(item)
    assert(item == "Base.Bandage")
    return F.loose
end
function inventory:getItemCountRecurse(item)
    assert(item == "Base.Bandage")
    return F.loose + F.bag
end

Perks.MAX = {}
function Perks.FromString(name)
    if name == "Woodwork" or name == "Axe" then return { getId = function() return name end } end
    return Perks.MAX
end

local player = { x = 7.2, y = 8.4, z = 1.1 }
F.player = player
function player:getX() return self.x end
function player:getY() return self.y end
function player:getZ() return self.z end
function player:getInventory() return inventory end
function getPlayer() if not F.noPlayer then return player end end
function getSpecificPlayer(index) assert(index == 0); return getPlayer() end

function ModData.get(key) assert(key == "LF_AddonsV1"); return F.modData[key] end
function ModData.add(key, value) assert(key == "LF_AddonsV1"); F.modData[key] = value end
function getText(key) return key end

function F.person(id, recruited)
    local record = { id = id, source = F.owner, recruited = recruited, actor = { x = 11.7, y = 9.3, z = 1 } }
    F.records[id] = record
    return record
end

SC.Registry = {
    byId = function(id) return F.records[id] end,
    isActive = function(actor, id) return F.records[id] and F.records[id].actor == actor end,
}
SC.PeopleStrangers = {
    source = function(record) return record.source end,
    is = function(record) return not record.recruited end,
    isFolk = function() return false end,
    isCampMember = function() return false end,
    bindStartupRecruitment = function(provider) F.recruitment = provider end,
}
Host.views = { readPerson = function(id, public14)
    assert(public14 and (id == "sc-example" or id == "sc-other"), "read the selected person")
    local record = F.records[id]
    if record and not F.missingSnapshot then
        local actor = record.actor
        return { recruited = record.recruited, x = actor.x, y = actor.y, z = actor.z }
    end
end }

local expectedKey = ({ ["example.courier"] = "jack", ["example.turnoff"] = "nora" })[F.owner] or "sarah"
local function lookup(owner, key)
    if owner == "test.nurse-table" or owner == "test.nurse-partial" then
        assert(key == expectedKey)
        if owner == "test.nurse-partial" then return F.partialId end
        return "sc-author-fixture"
    end
    assert(owner == F.owner and key == expectedKey, "lookup must use the declared story key")
    return F.id, F.fate
end
SC.People = {
    find = lookup,
    recruitmentCandidate = lookup,
    isSpawnFailure = function(reason) return reason == "square_unsafe" end,
    spawnStatus = function(handle, owner)
        assert(owner == F.owner and handle == #F.requests, "read the retained request for this add-on")
        return F.status or "pending", F.statusReason
    end,
    spawn = function(request, playerArg, fromAddon)
        assert(request.owner == F.owner and request.key == expectedKey, "spawn owner and key")
        assert(playerArg == nil and fromAddon == true and request.how == "walk_in"
            and request.recruited == false and request.stayGameHours == 48, "stranger walk-in options")
        assert(request.at.x == 7 and request.at.y == 8 and request.at.z == 1, "floor the player's spawn square")
        assert(type(request.canRecruit) == "function", "spawn carries recruitment gate")
        if expectedKey == "jack" then
            assert(request.identity.forename == "Jack" and request.identity.surname == "Wexler"
                and request.identity.gender == "male" and request.health == 70
                and #request.kit == 1 and request.kit[1] == "Base.Pen", "Jack's identity, injury and pen")
            -- The game run found him holding the pen, which can't be swapped then.
            assert(request.weapon and request.weapon.type == "Base.KitchenKnife",
                "Jack needs a better weapon than the pen")
        else
            assert(request.identity.forename == "Sarah" and request.identity.surname == "Miller"
                and request.identity.gender == "female" and request.identity.background == "nurse"
                and request.skills.Doctor == 5, "Sarah's identity and Doctor skill")
        end
        F.requests[#F.requests + 1] = request
        if F.refuseSpawn then return nil, "square_unsafe" end
        return #F.requests
    end,
}

-- Bind the real interaction registry and capture the rows drawn for this actor.
SC.ContextMenu = {
    group = function(menu, id, label)
        assert(id == "addon.interactions:" .. F.owner and type(label) == "string")
        return menu
    end,
    action = function(menu, id, label, binding, run, group, entry)
        assert(id == "addon.interaction:" .. F.owner .. ":" .. entry.name and binding.actor == menu.actor)
        menu[label] = function() return run(binding, group, entry) end
        return {}
    end,
}
function F.menu(record, label)
    local menu = { actor = record.actor }
    F.render(menu, { row = record })
    return menu[label]
end

-- Only the approach and hold are native. The real conversation model still
-- runs every availability check, choice, refusal and close.
local conversation, holding
SC.Positioning = {
    activeConversation = function(actor) if actor == holding then return conversation end end,
    beginConversation = function(actor, viewer, options)
        assert(viewer == player and options.action == "addon_dialogue" and options.engineRoute == true
            and not holding, "conversation approaches the local player")
        holding, conversation = actor, options
        return options.onReady()
    end,
    cancelConversation = function(actor, reason)
        assert(actor == holding and reason == "addon_dialogue_closed", "release the speaker")
        holding, conversation = nil, nil
    end,
}
function F.choice(label)
    local view = assert(SC.AddonDialogue.current(), "open conversation")
    for _, choice in ipairs(view.choices) do
        if choice.label == label then return choice.index, view.view end
    end
end
function F.pick(label)
    local index, view = F.choice(label)
    assert(index, "missing choice " .. label)
    return SC.AddonDialogue.choose(view, index)
end

local drain
local tasks = {
    lowestStockPriority = function(lane) assert(lane == "background"); return 2 end,
    register = function(name, interval, priority, fn, options)
        assert(name == "api.events" and interval == 1 and priority == 1 and options.addon == true)
        drain = fn
        return true
    end,
    unregister = function(name) assert(name == "api.events"); drain = nil end,
}
function F.emit(event, payload, extra)
    Bus.notify(event, payload or {}, extra)
    if drain then drain(nil, 10) end
    for _, record in ipairs(Host.ordered()) do
        assert(not record.errors.events, "unexpected error handling " .. event .. " for " .. record.id)
    end
end
function F.ready()
    Host.save.reachReady()
    F.emit("game.ready")
end
function F.boot()
    assert(Host.seal())
    SC.State = { active = true }
    Host.events.startRuntime(tasks, getTimestampMs)
    SC.ApiQuests.bindHost()
end
function F.restore(store)
    SC.AddonDialogue.reset()
    F.modData.LF_AddonsV1 = store
    Bus.notify("persistence-after-restore")
    SC.Quests.reset()
    SC.Quests.start()
end
function F.save()
    Bus.notify("persistence-after-save")
    return assert(Host.copyData(F.modData.LF_AddonsV1, { entries = 8192, depth = 10 }))
end
function F.quest(name) return SC.Quests.get(F.owner, name or "delivery") end

SC.OrderRegistry = { defineMenu = function(slot, rows)
    assert(slot == "person.tail" and #rows == 1)
    F.render = assert(rows[1].render)
end }
