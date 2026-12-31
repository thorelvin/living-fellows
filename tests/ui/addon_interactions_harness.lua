-- SPDX-License-Identifier: MIT
local T, SC = MEDICAL_CONTEXT_TEST, LivingFellows
local interactions, registry = SC.Interactions, SC.OrderRegistry
local restoreNative = T.installNativeMenus()
local entries, listened, calls = {}, {}, {}
local function body(id, recruited, source, faction)
    local actor = { id = id, alive = true }
    local row = { id = id, actor = actor, recruited = recruited, source = source,
        factionId = faction, personStayUntil = source and not recruited and 100 or nil }
    entries[id] = row
    return row
end

local member = { actorId = "sc-folk", alive = true }
local group = { id = "f-c6-actor", oddball = { id = "zeta.owner:friendly" } }
-- An add-on's own bandit camp (Add-on API, 0.27.470).
local campMember = { actorId = "sc-raider", alive = true }
local camp = { id = "f-c6-camp", archetype = "bandit_camp", addon = { id = "zeta.owner:raiders" } }
-- A robber held by an add-on's standoff (Add-on API, 0.27.471).
local robbing = {}
SC.AddonStandoff = { holds = function(record) return robbing[record.id] == true end }
SC.Registry = {
    byId = function(id) return entries[id] end,
    isActive = function(actor, id) return entries[id] and entries[id].actor == actor and not actor.retired end,
}
SC.GameplayUtil = { isDead = function(actor) return not actor.alive end }
SC.Factions = { affiliation = function(row)
    if row.factionId == group.id then return { member = member, group = group } end
    if row.factionId == camp.id then return { member = campMember, group = camp } end
end }

local companion = body("sc-companion", true)
local stranger = body("sc-stranger", false, "alpha.owner")
local folk = body("sc-folk", false, nil, group.id)
local raider = body("sc-raider", false, nil, camp.id)
local passerby = body("sc-passerby", false)
local future = body("sc-future", false, "missing.owner")
local log, oldPrint = {}, print
print = function(line)
    if line:find("[interactions]", 1, true) then log[#log + 1] = line else oldPrint(line) end
end

local function passed(name, id)
    return function(key)
        listened[name] = (listened[name] or 0) + 1
        return not id or key == id
    end
end

local function called(name)
    return function(id) calls[#calls + 1] = name .. ":" .. id end
end

local labelLocale = "Use the map"
SCBridge = {
    addonEnglishText = function(key) if key == "UI_C6_Menu_Map" then return "Use the map" end end,
    addonLocaleText = function(key) if key == "UI_C6_Menu_Map" then return labelLocale end end,
}
local inputs = { name = "map", label = { translate = "UI_C6_Menu_Map" },
    available = passed("z-map"), run = called("z-map") }
assert(interactions.register("zeta.owner", "Zeta", inputs) == "zeta.owner:map")
inputs.label.translate, inputs.run = "UI_Bad", function() error("original definition leaked") end
assert(interactions.register("alpha.owner", "Alpha", {
    name = "talk", label = "Check the perimeter", available = passed("a-talk"), run = called("a-talk"),
}))
assert(interactions.register("alpha.owner", "Alpha", {
    name = "note", label = "Take a note", available = passed("a-note", "sc-companion"), run = called("a-note"),
}))
assert(interactions.register("alpha.owner", "Alpha", {
    name = "availability_error", label = "Unavailable", available = function()
        listened.fail = (listened.fail or 0) + 1
        error("C6 fixture availability")
    end,
    run = function() error("a hidden entry fired") end,
}))
assert(interactions.register("alpha.owner", "Alpha", {
    name = "run_error", label = "Recount supplies", available = passed("a-run"),
    run = function(id) called("run_error")(id); error("C6 fixture click") end,
}))
local duplicate, reason, field = interactions.register("alpha.owner", "Alpha",
    { name = "talk", label = "Duplicate", available = passed("duplicate"), run = called("duplicate") })
assert(not duplicate and reason == "interaction_taken" and field == "name")
local invalid, invalidReason, field = interactions.register("alpha.owner", "Alpha",
    { name = "bad", label = { translate = "UI_C6_Missing" }, available = passed("bad"), run = called("bad") })
assert(not invalid and invalidReason == "text_key_not_found" and field == "label")
local fifth = { name = "fifth", label = "Off the list", available = passed("fifth"), run = called("fifth") }
for _ = 1, 2 do
    local refused, why = interactions.register("alpha.owner", "Alpha", fifth)
    assert(refused == nil and why == "interaction_limit_reached", "the per-owner cap leaked an index")
end

local function menuFor(row)
    local menu = T.nativeMenu()
    T.nativeRoot = menu
    menu:addOption("Talk", nil, function() end)
    menu:addOption("Orders", nil, function() end)
    registry.renderMenu("person.tail", menu, { row = row, player = T.doctor })
    return menu
end

local function child(menu, index)
    local item = assert(menu.options[index])
    return assert(menu:getSubMenu(item.subOption))
end

local function key(option)
    return option and option.scMenuKey
end

local function click(option)
    return option.onSelect(option.target, option.param1, option.param2)
end

assert(not listened["a-talk"] and #calls == 0, "callbacks ran before menu build")
local menu = menuFor(companion)
assert(#menu.options == 4 and menu.options[1].name == "Talk" and menu.options[2].name == "Orders"
    and key(menu.options[3]) == "addon.interactions:alpha.owner"
    and key(menu.options[4]) == "addon.interactions:zeta.owner", "the owner submenus moved stock groups")
local alpha, zeta = child(menu, 3), child(menu, 4)
assert(#alpha.options == 3 and key(alpha.options[1]) == "addon.interaction:alpha.owner:note"
    and key(alpha.options[2]) == "addon.interaction:alpha.owner:run_error"
    and key(alpha.options[3]) == "addon.interaction:alpha.owner:talk"
    and #zeta.options == 1 and zeta.options[1].name == "Use the map", "incorrect menu row order or text")
assert(click(alpha.options[1]) and click(zeta.options[1]))
assert(listened["a-note"] == 1 and listened["z-map"] == 1
    and calls[1] == "a-note:sc-companion" and calls[2] == "z-map:sc-companion", "click reran availability")
local okay, failure = click(alpha.options[2])
assert(not okay and failure == "addon_callback_failed" and alpha.options[2].notAvailable)
assert(not click(alpha.options[2]) and #calls == 3, "a failed click did not disable itself")

labelLocale = "Voir la carte"
local refreshed = menuFor(companion)
assert(#child(refreshed, 3).options == 2 and child(refreshed, 4).options[1].name == labelLocale
    and listened.fail == 2 and #log == 2, "translation, isolated disable or once-only log failed")
robbing["sc-stranger"] = true
assert(#menuFor(stranger).options == 2, "a robber in its add-on's standoff got its interactions")
robbing["sc-stranger"] = nil
local walkIn = menuFor(stranger)
assert(#walkIn.options == 3 and walkIn.options[3].name == "Alpha" and #child(walkIn, 3).options == 1,
    "a stranger saw another add-on's interaction")
-- During an escort the stranger is marked recruited, but only its own add-on's actions apply.
SC.PeopleEscort = { isEscorted = function(record) return record.id == "sc-stranger" end }
entries["sc-stranger"].recruited = true
local withEscort = menuFor(stranger)
assert(#withEscort.options == 3 and withEscort.options[3].name == "Alpha",
    "an escorted stranger took another add-on's interactions")
entries["sc-stranger"].recruited, SC.PeopleEscort = false, nil
local target = child(walkIn, 3).options[1]
local localFolk = menuFor(folk)
assert(#localFolk.options == 3 and localFolk.options[3].name == "Zeta"
    and #child(localFolk, 3).options == 1, "a Folk member did not show its owner's submenu")
local folkOption = child(localFolk, 3).options[1]
assert(#menuFor(passerby).options == 2 and #menuFor(future).options == 2,
    "stock or missing-owner stranger received entries")
-- The add-on's own camp member is its person but takes none of its actions;
-- the same member of a household would.
assert(SC.PeopleStrangers.source(entries["sc-raider"]) == "zeta.owner" and #menuFor(raider).options == 2,
    "an add-on's own bandit got its interactions")
camp.archetype = "barricaded_household"
assert(#menuFor(raider).options == 3 and menuFor(raider).options[3].name == "Zeta",
    "a household member of the same add-on lost its interactions")
camp.archetype = "bandit_camp"
member.actorId = "sc-someone-else"
assert(#menuFor(folk).options == 2, "a stale Folk member acquired another actor's interactions")
assert(not click(folkOption), "a stale Folk choice ran after losing ownership")
member.actorId = folk.id

local oldActor = stranger.actor
stranger.actor = { id = stranger.id, alive = true }
assert(not click(target) and #calls == 3, "a context click ran against a replacement actor")
stranger.actor = oldActor
assert(click(target) and calls[4] == "a-talk:sc-stranger")
stranger.actor.alive = false
assert(#menuFor(stranger).options == 2 and not click(target), "a dead actor remained selectable")
stranger.actor.alive = true
stranger.runtime = { removalPending = true }
assert(#menuFor(stranger).options == 2 and not click(target), "a departing actor remained selectable")
for index = 1, 11 do
    local owner = "fixture-" .. math.floor((index - 1) / 4)
    assert(interactions.register(owner, owner, { name = "slot_" .. index, label = "Reserved",
        available = function() return false end, run = called(owner) }))
end
local extra = { name = "one", label = "Rejected", available = passed("extra"), run = called("extra") }
for _ = 1, 2 do
    local refused, why = interactions.register("overflow.owner", "Overflow", extra)
    assert(refused == nil and why == "interaction_limit_reached", "the global cap leaked an index")
end
assert(#menuFor(companion).options == 4 and not listened.extra and not listened.fifth,
    "a capacity rejection left a selectable entry")
print = oldPrint
restoreNative()
SC_TEST_REPORT = "C6 interactions pass native menu order, owner eligibility, translation, callback custody and errors"
