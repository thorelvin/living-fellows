-- SPDX-License-Identifier: MIT
local SC, kit = LivingFellows, SC_ADDON_KIT
local Definitions = {}
SC_ADDON_KIT_DEFINITIONS14 = Definitions

local function add(owner, name, field, value, bytes)
    if value ~= nil then SCVoiceTextDump.add(kit.rows, owner, name, field, 1, value, bytes) end
end

local function person(owner, name, index, value)
    kit.notePerson(owner, name, value)
    local path = name .. "[" .. index .. "]"
    add(owner, path .. ".forename", "folk-name", value.identity.forename)
    add(owner, path .. ".surname", "folk-name", value.identity.surname)
end

local function dialogue(owner, entry)
    local name = owner .. ":" .. entry.name
    assert(SC.AddonDialogue.has(owner, entry.name), "conversation failed to bind: " .. name)
    local checked = {}
    local function visit(nodeId)
        if checked[nodeId] then return end
        local node = assert(entry.nodes[nodeId], name .. ".nodes." .. nodeId .. " is missing")
        checked[nodeId] = true
        for index, choice in ipairs(node.choices) do
            add(owner, name .. ".nodes." .. nodeId .. ".choices[" .. index .. "].label", "dialogue-choice", choice.label)
            if choice.next then visit(choice.next) end
        end
        SCVoiceTextDump.pool(kit.rows, owner, name .. ".nodes." .. nodeId, "dialogue-line", node.text)
    end
    visit(entry.start)
    for nodeId in pairs(entry.nodes) do
        assert(checked[nodeId], name .. ".nodes." .. nodeId .. " is unreachable from start")
    end
    if entry.topic then add(owner, name .. ".topic", "dialogue-topic", entry.topic.label, 48) end
end

local function quest(handle, owner)
    local lengths = { title = 64, text = 400, giver = 96, place = 96 }
    local count = 0
    for _, name in ipairs(assert(handle.quests.list())) do
        local entry = assert(handle.quests.get(name))
        local qualified = owner .. ":" .. name
        for key, bytes in pairs(lengths) do add(owner, qualified, "quest-" .. key, entry[key], bytes) end
        for index, step in ipairs(entry.steps or {}) do
            add(owner, qualified .. ".steps[" .. index .. "]", "quest-step", step.text, 120)
        end
        count = count + 1
    end
    return count
end

function Definitions.collect()
    local count = { dialogue = 0, folk = 0, groups = 0, npcs = 0, scenarios = 0, quests = 0, notes = 0 }
    for _, owner in ipairs(SC.ApiHost.ordered()) do
        local record = assert(kit.records[owner.id])
        for _, entry in ipairs(owner.dialogueDefinitions or {}) do
            dialogue(owner.id, entry)
            count.dialogue = count.dialogue + 1
        end
        for _, entry in ipairs(owner.folkDefinitions or {}) do
            if entry.placed then
                assert(record.handle.folk.get(entry.name), "placed Folk failed to bind: " .. entry.id)
                for index, point in ipairs(entry.route and entry.route.points or {}) do
                    add(owner.id, entry.id .. ".route.points[" .. index .. "]", "folk-line", point.say)
                end
                count.folk = count.folk + 1
            end
        end
        for _, entry in ipairs(owner.groupDefinitions or {}) do
            assert(SC.AddonGroups.template(entry.id), "group failed to bind: " .. entry.id)
            add(owner.id, entry.id, "group-label", entry.label, 48)
            for index, value in ipairs(entry.members) do person(owner.id, entry.name, index, value) end
            count.groups = count.groups + 1
        end
        for _, entry in ipairs(owner.npcDefinitions or {}) do
            assert(record.handle.npcs.status(entry.name), "NPC kind failed to bind: " .. entry.name)
            count.npcs = count.npcs + 1
        end
        for _, entry in ipairs(owner.scenarioDefinitions or {}) do
            local status = record.handle.definitions.get("scenarios", entry.name)
            assert(status and status.state == "ready", "scenario failed to bind: " .. entry.id)
            add(owner.id, entry.id, "scenario-label", entry.label, 48)
            add(owner.id, entry.id, "scenario-description", entry.description, 400)
            if entry.site then add(owner.id, entry.id .. ".site", "scenario-label", entry.site.label, 48) end
            if entry.outfit then
                add(owner.id, entry.id .. ".outfit.player", "scenario-outfit", entry.outfit.player, 120)
                add(owner.id, entry.id .. ".outfit.partner", "scenario-outfit", entry.outfit.partner, 120)
            end
            for index, value in ipairs(entry.people) do person(owner.id, entry.name, index, value) end
            count.scenarios = count.scenarios + 1
        end
        count.quests = count.quests + quest(record.handle, owner.id)
        for _, entry in ipairs(owner.noteDefinitions or {}) do
            add(owner.id, owner.id .. ":" .. entry.name, "note-title", entry.title, 80)
            add(owner.id, owner.id .. ":" .. entry.name, "note-text", entry.text, 3000)
            count.notes = count.notes + 1
        end
    end
    local total = count.dialogue + count.folk + count.groups + count.npcs + count.scenarios + count.quests + count.notes
    if total == 0 then return end
    return "ADDON_KIT_DEFINITIONS_PASS dialogue=" .. count.dialogue .. " folk=" .. count.folk
        .. " groups=" .. count.groups .. " npcs=" .. count.npcs .. " scenarios=" .. count.scenarios
        .. " quests=" .. count.quests .. (count.notes > 0 and " notes=" .. count.notes or "")
end

local function plural(count, one, many) return count .. " " .. (count == 1 and one or many) end

-- Tell the author which parts of the add-on only a played save can test.
function Definitions.untested()
    local lines = {}
    local function say(owner, text) lines[#lines + 1] = "ADDON_KIT_NOT_TESTED " .. owner .. ": " .. text end
    for _, owner in ipairs(SC.ApiHost.ordered()) do
        local record = assert(kit.records[owner.id])
        local talks, choices = 0, 0
        for _, entry in ipairs(owner.dialogueDefinitions or {}) do
            talks = talks + 1
            for _, node in pairs(entry.nodes) do choices = choices + #node.choices end
        end
        if talks > 0 then
            say(owner.id, plural(talks, "conversation", "conversations") .. " with " .. plural(choices, "choice", "choices")
                .. ". The text was checked, but no choice was picked.")
        end
        local actions = 0
        for _, observed in pairs(record.interactions) do
            if observed.calls == 0 then actions = actions + 1 end
        end
        if actions > 0 then say(owner.id, plural(actions, "menu action was", "menu actions were") .. " not used.") end
        local entries = #assert(record.handle.quests.list())
        say(owner.id, "Notebook text written later in the story. This run saw "
            .. plural(entries, "entry", "entries") .. ".")
        say(owner.id, "people arriving, talking or leaving, and lines sent with people.say or player.think.")
    end
    return table.concat(lines, "\n")
end
