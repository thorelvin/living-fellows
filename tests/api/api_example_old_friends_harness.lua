-- SPDX-License-Identifier: MIT
local SC, F = LivingFellows, SCExampleTest
local Host = SC.ApiHost
local homes = {
    lowell = { "Lowell Embry", 11019, 9421, 20, "ConstructionWorker",
        "Lowell Embry. I built half the porches on this road. Mind the second step." },
    beverly = { "Beverly Kirby", 8140, 11735, 25, "Fireman",
        "Kirby, Rosewood Fire. The crew's gone, but the door still locks." },
    roy = { "Roy Mattingly", 11143, 6863, 20, "Retiree",
        "Roy Mattingly. You haven't run into a carpenter named Lowell, have you? Down in Muldraugh?" },
}
local groups, behaviors, placements, lines = {}, {}, {}, {}
local player = getPlayer()
local function nameOf(id)
    local owner, name = string.match(id, "^(.-):(.+)$")
    assert(owner == F.owner and homes[name], "registered Folk ID " .. tostring(id))
    return name
end
SC.FolkMoves = { style = function(style, options)
    assert(style == "post" and options.anyArea, "all three Folk hold a home post")
    local home = homes[nameOf(options.folk)]
    local at = options.post()
    assert(at.x == home[2] and at.y == home[3] and at.z == 0, "home post uses the supplied coordinates")
    return {}
end }
SC.Oddballs = {
    add = function(template, behavior)
        local name = nameOf(template.id)
        local home = homes[name]
        assert(not groups[name] and template.name == home[1] and template.placed.x == home[2]
            and template.placed.y == home[3] and template.placed.z == 0 and template.placed.radius == home[4],
            "bind the named Folk once at the right home and radius")
        local record = F.person("sc-" .. name, false)
        local member = { actorId = record.id, alive = true }
        local group = { id = name, oddball = { id = template.id }, members = { member } }
        record.group, group.actor = group, record.actor
        groups[name], behaviors[name], placements[name] = group, behavior, template.placed
        return true
    end,
    placedHome = function(id) return placements[nameOf(id)] end,
    folkRecord = function(id)
        local group = groups[nameOf(id)]
        return group and { group = group, appeared = true } or nil
    end,
    canRecruit = function(group) return behaviors[group.id].canRecruit(group) end,
    markMet = function(group, kind, actor)
        assert(groups[group.id] == group and kind == "faction" and actor == group.actor)
        group.discovered = true
    end,
    say = function(actor, text, options)
        local name = nameOf(options.id)
        assert(groups[name].actor == actor)
        if options.beat == "greet" then
            assert(text == homes[name][6], "authored greeting")
        else
            assert(name == "beverly" and options.beat == "thanks"
                and text == "That's the first good thing to come through that door in a while. All right. I'd ride with you.",
                "Beverly thanks the player after the delivery")
        end
        lines[#lines + 1] = name .. ":" .. options.beat
        return true
    end,
}
SC.OddballKit.livingActor = function(group) return group.actor end
SC.OddballKit.seenWithin = function(actor, viewer, radius)
    assert(actor and viewer == player and radius == 6)
    return true
end
SC.OddballKit.ageHours = function() return 72 end
SC.Factions = {
    affiliation = function(record)
        local group = record.group
        assert(group.actor == record.actor)
        return { group = group, member = group.members[1] }
    end,
    memberIsPresent = function(member)
        assert(F.records[member.actorId].group.members[1] == member)
        return member.alive and not member.hibernated
    end,
    presentCount = function(group)
        assert(group.members == groups[group.id].members)
        return #group.members
    end,
}
SC.Config._setForTests("factionRecruitmentEnabled", true)

local attempts, transfers = 0, 0
SC.Trade = {
    hasPendingFaction = function(id) assert(groups[id]); return false end,
    exchangeFolk = function(group, actor, viewer, ask, give, finalize)
        attempts = attempts + 1
        assert(group == groups.beverly and actor == group.actor and viewer == player
            and #ask == 2 and ask[1] == "Base.Bandage" and ask[2] == "Base.Bandage" and #give == 0,
            "Beverly asks for exactly two bandages and gives no item")
        if attempts == 1 then return false, "item_missing" end
        assert(F.loose + F.bag == 2 and finalize(), "successful exchange includes the thanks")
        F.loose, F.bag, transfers = 0, 0, transfers + 2
        return true
    end,
}

Host.bindFolk(SC.AddonFolk.binder(Host.guard, Host.isPublic13, SC.ApiDialogue))
F.boot()
F.restore(nil)
local definitions = Host.ordered()[1].folkDefinitions
assert(#definitions == 3, "three definitions queued through SCFolkDefinition")
for _, definition in ipairs(definitions) do
    assert(groups[nameOf(definition.id)], "the Folk definition bound: " .. definition.id)
    local home = homes[nameOf(definition.id)]
    assert(definition.identity.outfit == home[5], "Folk outfit")
end
local profile = SC.AddonFolk.startingProfile(F.owner .. ":lowell")
assert(profile and profile.background == "carpenter" and #profile.skills == 2
    and profile.skills[1].id == "Axe" and profile.skills[1].level == 3
    and profile.skills[2].id == "Woodwork" and profile.skills[2].level == 5, "Lowell starts with his trade skills")
player.z = 1
local function available(name, id)
    for _, option in ipairs(behaviors[name].menuOptions(groups[name], player, groups[name].actor)) do
        if option.id == id then
            if id == "supplies" then assert(option.label == "Give Beverly two bandages") end
            return option.enabled
        end
    end
    return false
end
local function greet(name)
    assert(behaviors[name].pulse(groups[name], player, 1000) and lines[#lines] == name .. ":greet")
end
local ask = ":recruitment_ask"
greet("roy")
assert(not available("roy", ask), "Roy is closed before meeting Lowell, even with a Lowell record")
local lowell = groups.lowell
groups.lowell = nil
assert(not behaviors.roy.canRecruit(groups.roy), "no Lowell record also keeps Roy closed")
groups.lowell = lowell
greet("lowell")
assert(available("lowell", ask), "Lowell's real recruitment summary exposes the ask row")
assert(groups.lowell.recruitment == nil, "reading the menu does not initialize live recruitment state")
local lowellRecord = F.records[groups.lowell.members[1].actorId]
lowellRecord.group = { id = lowell.id, actor = lowell.actor, members = lowell.members, oddball = { id = lowell.oddball.id } }
assert(not available("lowell", ask), "a matching group ID with a different story cannot recruit the candidate")
lowellRecord.group = lowell

-- A rule that reads the recruitment summary itself must not call itself again.
local definition = Host.ordered()[1].folkDefinitions[1]
assert(nameOf(definition.id) == "lowell")
local rule, calls = definition.canRecruit, 0
definition.canRecruit = function()
    calls = calls + 1
    assert(calls < 5, "the rule called itself")
    return SC.FactionRecruitment.summary(groups.lowell).canAsk == false
end
assert(available("lowell", ask) and calls == 1, "a nested read answers no and runs the rule once")
definition.canRecruit = rule

local lowellStatus = assert(SC.AddonFolk.status(F.owner .. ":lowell"), "Lowell has a public status")
assert(lowellStatus.met, "the bound greeting marks Lowell met")
assert(available("roy", ask), "meeting Lowell opens Roy")
greet("beverly")
assert(not available("beverly", ask) and not available("beverly", "supplies"), "Beverly starts closed")
F.loose = 1
assert(not available("beverly", "supplies") and not available("beverly", ask), "one loose bandage is insufficient")
F.loose = 2
assert(available("beverly", "supplies"), "two loose bandages qualify")
F.loose, F.bag = 0, 1
assert(not available("beverly", "supplies"), "one bandage in a bag is insufficient")
F.bag = 2
assert(available("beverly", "supplies"), "two bandages in a bag qualify")
local beverly, behavior = groups.beverly, behaviors.beverly
assert(not behavior.action(beverly, "supplies", player) and transfers == 0 and not available("beverly", ask)
    and available("beverly", "supplies") and lines[#lines] == "beverly:greet", "refused delivery leaves her offer open")
assert(behavior.action(beverly, "supplies", player) and transfers == 2 and lines[#lines] == "beverly:thanks")
assert(beverly.oddball.stage == "supplied" and available("beverly", ask), "delivery opens recruitment")
F.loose = 2
assert(not available("beverly", "supplies") and not behavior.action(beverly, "supplies", player)
    and attempts == 2, "delivery stays closed even with more bandages")
SC_TEST_REPORT = "API_EXAMPLE_OLD_FRIENDS_PASS"
