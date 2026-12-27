-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local World = SC_ADDON_KIT_WORLD_TOOLS
local Folk = {}
SC_ADDON_KIT_FOLK = Folk

local checkpoint = "SC_ADDON_KIT_FOLK_WORLDS"
local oddballs, factions = SC.Oddballs, SC.Factions

local function clearById(group, id)
    assert(group and group.oddball.id == id, "saved Folk group lost its encounter identity: " .. id)
    return group
end

local function count(inventory, kind)
    local total = 0
    for _, item in ipairs(inventory.items) do
        if item.kind == kind then total = total + 1 end
    end
    return total
end

local function seedPayment(world, inventory, ask)
    local required = {}
    for _, kind in ipairs(ask or {}) do required[kind] = (required[kind] or 0) + 1 end
    for kind, amount in pairs(required) do
        for _ = count(inventory, kind) + 1, amount do inventory:AddItem(world.item(kind)) end
    end
end

local function spawn(world, id, definition, ordinal)
    local template = assert(oddballs.definition(id), "registered Folk could not spawn: " .. id)
    local tile = world.tile
    tile.room = definition.where.rooms and definition.where.rooms[1]
        or definition.where.roomContains and definition.where.roomContains[1]
    local point = { x = tile.x, y = tile.y, z = tile.z }
    local group, reason = factions.createOddballGroup({
        kind = template.kind, room = tile.room, spawn = point,
        house = { id = "kit-folk-site-" .. ordinal, anchor = point, interior = { point },
            openings = {}, bounds = { x1 = 100, y1 = 100, x2 = 104, y2 = 104, z = 0 } },
    }, template)
    assert(group, id .. ": " .. tostring(reason))
    local actorId = "sc-kit-folk-" .. ordinal
    local record
    local begin, poll = SC.Actor.beginSpawn, SC.Actor.pollSpawn
    SC.Actor.beginSpawn = function(square, profile)
        assert(square == tile and profile.identity.forename == definition.identity.forename
            and profile.identity.surname == definition.identity.surname
            and profile.identity.outfit == definition.identity.outfit)
        record = world.actor(actorId, false, group.id)
        assert(profile.initialize(record.actor, record))
        return { actor = record.actor }
    end
    SC.Actor.pollSpawn = function(ticket) return ticket.actor end
    local queued, issue = factions._beginNextSpawnForTests(world.player)
    assert(queued, tostring(issue))
    -- The actual faction pulse settles the native spawn ticket before optional work.
    factions.pulse(world.player, 1000, function() return 0 end)
    SC.Actor.beginSpawn, SC.Actor.pollSpawn = begin, poll
    assert(record and group.members[1].actorId == actorId and group.oddball.spawned,
        "Folk spawn did not commit")
    for _, kind in ipairs(definition.kit) do
        assert(count(record.actor.inventory, kind) > 0, "Folk spawn did not seed " .. kind)
    end
    for _, skill in ipairs(definition.skills or {}) do
        assert(record.actor:getPerkLevel(Perks.FromString(skill.id)) == skill.level,
            "Folk spawn did not set " .. skill.id)
    end
    return group, record
end

local function exercise(world, id, definition, ordinal)
    local group, record = spawn(world, id, definition, ordinal)
    local actor, player = record.actor, world.player
    local previousHour = world.hour
    world.hour = math.max(80, (definition.firstDay or 0) * 24 + 8)
    local before = #world.spoken
    local handled, why = oddballs.pulseGroup(group, player, 2000)
    assert(handled and group.discovered, id .. ": " .. tostring(why))
    if definition.lines.greet then
        assert(group.oddball.greeted and #world.spoken > before and world.spoken[#world.spoken].actor == actor,
            id .. " did not greet the player")
    end

    local trades, speech = 0, 0
    local previousRun = SC.FolkExchange.run
    SC.FolkExchange.run = function(current, from, with, result, say)
        assert(current == group and from == actor and with == player)
        local payment, stock = player.inventory, actor.inventory
        seedPayment(world, payment, result.ask)
        local playerBefore, stockBefore = #payment.items, #stock.items
        local accepted, detail = previousRun(current, from, with, result, say)
        local asked, given = #(result.ask or {}), #(result.give or {})
        if accepted then
            assert(#payment.items == playerBefore - asked + given
                and #stock.items == stockBefore + asked - given, "Folk item exchange changed ownership incorrectly")
            if asked + given > 0 then trades = trades + 1 end
            if result.say then speech = speech + 1 end
        end
        return accepted, detail
    end

    local choices, finished, results = 0, {}, {}
    for _ = 1, #definition.menu do
        local choice
        for _, option in ipairs(oddballs.menuOptions(group, player, actor)) do
            if option.enabled and not finished[option.id] and string.sub(option.id, 1, 1) ~= ":" then
                choice = option.id
                break
            end
        end
        if not choice then break end
        local accepted, reason = oddballs.storyAction(group.id, choice, player)
        results[#results + 1] = choice .. "=" .. tostring(reason or accepted)
        assert(accepted or reason == "folk_choice_declined" or reason == "folk_choice_items_missing",
            id .. "." .. choice .. ": " .. tostring(reason))
        finished[choice] = true
        if accepted then choices = choices + 1 end
    end
    SC.FolkExchange.run = previousRun

    local stageBeforeRecruitment = group.oddball.stage
    local joined = false
    if oddballs.canRecruit(group) then
        assert(oddballs.storyAction(group.id, ":recruitment_ask", player))
        assert(oddballs.storyAction(group.id, ":recruitment_trial", player))
        local accepted, reason = SC.FactionRecruitment.decide(group, player, "join")
        assert(accepted, id .. ": " .. tostring(reason))
        assert(group.recruitment.status == "joined" and group.recruitment.joinedActorId == record.id
            and record.recruited == true and record.factionId == nil,
            "the permanent Folk recruitment did not commit")
        local command = SC.Commands.peek(actor)
        assert(command.folk == id and SC.FolkIdentity.recruitedVoice(command) == definition.voice,
            "recruitment did not preserve the Folk identity and voice")
        joined = true
    end
    if id == "example.lynn-repair:lynn" then
        assert(choices == 2 and finished.ask_shop and finished.trade and trades == 1 and speech == 2
            -- Since 0.27.464 the add-on's stage stays its own after joining;
            -- LF's ending is the Folk's status (lf.folk.get).
            and stageBeforeRecruitment == "traded" and joined and group.oddball.stage == "traded"
            and SC.AddonFolk.status(id).state == "recruited"
            and count(player.inventory, "Base.Needle") == 1 and count(player.inventory, "Base.Thread") == 1
            and count(actor.inventory, "Base.NailsBox") == 1,
            "Lynn's example did not exercise its whole story: " .. table.concat(results, ", ")
                .. ", stage=" .. tostring(group.oddball.stage) .. ", joined=" .. tostring(joined))
    end
    world.hour = previousHour
    return { id = id, group = group.id, stage = group.oddball.stage,
        joined = joined and record.id or nil, choices = choices, trades = trades }
end

function Folk.installed(records)
    local definitions, order = {}, {}
    for _, record in pairs(records) do
        for id, definition in pairs(record.folk or {}) do
            definitions[id], order[#order + 1] = definition, id
        end
    end
    if #order == 0 then return end
    table.sort(order)
    local world = World.open()
    local wasRecruitmentEnabled = SC.GameplayUtil.config("factionRecruitmentEnabled")
    SC.Config._setForTests("factionRecruitmentEnabled", true)
    local saved, choices, trades, recruited = {}, 0, 0, 0
    for ordinal, id in ipairs(order) do
        local outcome = exercise(world, id, definitions[id], ordinal)
        saved[ordinal] = outcome
        choices, trades = choices + outcome.choices, trades + outcome.trades
        if outcome.joined then recruited = recruited + 1 end
    end
    SC.Config._setForTests("factionRecruitmentEnabled", wasRecruitmentEnabled)
    world.close()
    ModData.add(checkpoint, saved)
    return "ADDON_KIT_FOLK_PASS definitions=" .. #saved .. " choices=" .. choices
        .. " trades=" .. trades .. " recruited=" .. recruited
end

function Folk.removed(seedWorld)
    local saved = seedWorld[checkpoint]
    if not saved then return end
    local world = World.open()
    world.hidden = true
    for _, outcome in ipairs(saved) do
        local group = clearById(factions.group(outcome.group), outcome.id)
        assert(oddballs.isMissingAddon(group) and group.oddball.stage == outcome.stage)
        if outcome.joined then
            local retained, reason = oddballs.pulseMissingAddon(group, world.player, 1000)
            assert(retained and reason == "recruited" and group.recruitment.joinedActorId == outcome.joined,
                "removing the Folk definition removed its recruited companion")
        else
            assert(not oddballs.pulseMissingAddon(group, world.player, 1000))
            assert(oddballs.pulseMissingAddon(group, world.player, 20000),
                "an unrecruited Folk did not retire unseen after removing its definition")
        end
    end
    world.close()
    return "ADDON_KIT_FOLK_REMOVAL_PASS"
end

function Folk.restored(seedWorld)
    local saved = seedWorld[checkpoint]
    if not saved then return end
    for _, outcome in ipairs(saved) do
        assert(oddballs.definition(outcome.id), "Folk definition did not rebind on reinstall")
        if outcome.joined then
            local group = clearById(factions.group(outcome.group), outcome.id)
            assert(group.oddball.stage == outcome.stage and group.recruitment.status == "joined"
                and group.recruitment.joinedActorId == outcome.joined, "reinstall reset a completed Folk story")
        end
    end
    return "ADDON_KIT_FOLK_REINSTALL_PASS"
end
