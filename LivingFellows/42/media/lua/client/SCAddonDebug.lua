-- SPDX-License-Identifier: MIT
-- Tools for add-on authors, only while the game runs in debug mode: a
-- right-click menu listing each add-on's Strange Folk and groups. It can
-- make a random one appear near the player, tell how one is doing, show a
-- fixed home, take one away so they can appear again, and offer the story
-- choice again. Answers show above the player and in full in console.txt.
--
-- The work is done by the records' owners (SCOddballs, SCFactions,
-- SCAddonGroups, SCScenarios), and each of them checks debug mode itself.
local SC = LivingFellows
local Debug = {}
SC.AddonDebug = Debug

local KEY = "addon-debug"
local HIDE_OPTION = "UI.HideDebugContextMenuOptions"

local readRows

-- SCApiHealth hands over the add-ons: rows of id, name, folk and groups.
function Debug.bindRows(callback)
    readRows = callback
end

local function U() return SC.GameplayUtil end
local function text(key, ...) return SC.UI.text("UI_SC_AddonDebug_" .. key, ...) end

-- Reasons with a sentence of their own; others are shown as their code.
local REASONS = {
    placed_home = true, not_appeared = true, joined_player = true, oddball_already_created = "appeared",
    group_already_created = "appeared", no_eligible_loaded_site = "no_place", no_stories = true,
    story_starting = true, trade_unfinished = true, oddballs_disabled = "switched_off",
    households_disabled = "switched_off", bandits_disabled = "switched_off",
    no_valid_loaded_house = "no_place", native_actor_capacity_reached = "full",
    oddball_spawn_pending = "busy", group_spawn_active = "busy",
}

local function reasonText(reason)
    local known = REASONS[string.match(tostring(reason), "^[^:]+")]
    if known then return text("Reason_" .. (known == true and reason or known)) end
    return text("Reason_other", tostring(reason))
end

local function say(player, message, ...)
    U().call(player, "setHaloNote", message)
    for _, line in ipairs({ message, ... }) do print("[LivingFellows/debug] " .. line) end
end

function Debug.enabled()
    return U().debugMode() and SC.State ~= nil and SC.State.active == true and readRows ~= nil
end

local function hidden()
    local options = type(getDebugOptions) == "function" and getDebugOptions() or nil
    return options ~= nil and select(1, U().call(options, "getBoolean", HIDE_OPTION)) == true
end

-- Both kinds behind one shape: status(), spawn(player), restart(player).
local function folkEntry(id)
    local definition = SC.Oddballs.definition(id)
    return definition and {
        id = id, name = definition.name, home = definition.placed,
        status = function() return SC.AddonFolk.status(id) end,
        spawn = function(player) return SC.Oddballs.debugSpawnAddon(player, id) end,
        restart = function(player) return SC.Oddballs.debugStartOver(id, player) end,
    }
end

local function groupEntry(id)
    local template = SC.AddonGroups.template(id)
    return template and {
        id = id, home = template.placed,
        name = template.label and SC.AddonText.resolve(template.label, 48) or string.match(id, "([^:]+)$"),
        status = function() return SC.AddonGroups.status(id) end,
        spawn = function(player) return SC.Factions.debugSpawnAddonGroup(player, id) end,
        restart = function(player) return SC.AddonGroups.debugStartOver(id, player) end,
    }
end

-- An add-on's Folk, then its groups, in the order it defined them. One LF
-- refused when the world loaded isn't here; the support report names it.
function Debug.entries(row)
    local entries = {}
    for _, id in ipairs(row.folk) do entries[#entries + 1] = folkEntry(id) end
    for _, id in ipairs(row.groups) do entries[#entries + 1] = groupEntry(id) end
    return entries
end

local function flatten(value, prefix, lines)
    local keys = {}
    for key in pairs(value) do keys[#keys + 1] = key end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    for _, key in ipairs(keys) do
        local path = prefix .. (type(key) == "number" and "[" .. key .. "]" or (prefix == "" and "" or ".") .. key)
        if type(value[key]) == "table" then
            flatten(value[key], path, lines)
        else
            lines[#lines + 1] = "    " .. path .. " = " .. tostring(value[key])
        end
    end
    return lines
end

function Debug.spawn(entry, player)
    local spawned, reason = entry.spawn(player)
    say(player, spawned and text("Coming", entry.name) or reasonText(reason), entry.id .. ": " .. tostring(reason))
end

-- What lf.folk.get or lf.groups.get returns, field by field.
function Debug.status(entry, player)
    local status = entry.status()
    local waiting = entry.home and status.state == "waiting" and SC.PlacedSites.waitingReason(entry.id)
    say(player, text("Status", entry.name, status.state), unpack(flatten(status, "",
        { entry.id .. (waiting and ": waiting for " .. tostring(waiting) or "") })))
end

function Debug.home(entry, player)
    local home = entry.home
    local x, y = U().position(player)
    local away = x and math.floor(math.sqrt((home.x - x) ^ 2 + (home.y - y) ^ 2)) or "?"
    say(player, text("Home", entry.name, home.x .. ", " .. home.y .. ", " .. home.z, away))
end

function Debug.restart(entry, player)
    local done, reason = entry.restart(player)
    say(player, done and text("Removed", entry.name) or reasonText(reason),
        entry.id .. ": " .. (done and "removed, can appear again" or tostring(reason)))
end

function Debug.offerStory(player)
    local offered, reason = SC.Scenarios.debugOffer()
    -- A window that failed once this session gets another try.
    if offered and SC.ScenarioUI then SC.ScenarioUI.reset() end
    if not offered then say(player, reasonText(reason)) end
end

local function addEntry(menus, menu, entry, player)
    local child = menus.group(menu, KEY .. "." .. entry.id, entry.name)
    local waiting = entry.status().state == "waiting"
    local function action(key, label, callback, refusal)
        local option = menus.action(child, key, text(label), nil, function() callback(entry, player) end)
        if refusal then menus.reason(option, text("Reason_" .. refusal)) end
    end
    action("spawn", "Spawn", Debug.spawn, entry.home and "placed_home" or not waiting and "appeared" or nil)
    action("status", "ShowStatus", Debug.status)
    if entry.home then action("home", "ShowHome", Debug.home) end
    action("restart", "StartOver", Debug.restart, waiting and "not_appeared" or nil)
end

-- SCUIContext's world menu, before anything there can end it early.
function Debug.fill(context, player)
    if not Debug.enabled() or hidden() then return end
    local menus = SC.ContextMenu
    local stories = SC.Scenarios.count() > 0
    local shown = {}
    for _, row in ipairs(readRows()) do
        local entries = Debug.entries(row)
        if #entries > 0 then shown[#shown + 1] = { id = row.id, name = row.name, entries = entries } end
    end
    if #shown == 0 and not stories then return end
    local root = menus.group(context, KEY, text("Menu"))
    for _, option in ipairs(context.options) do
        if option.scMenuKey == KEY then
            option.scLFWorld = true
            option.iconTexture = getTexture("media/textures/Item_Plumpabug_Left.png")
        end
    end
    for _, row in ipairs(shown) do
        local menu = menus.group(root, KEY .. "." .. row.id, row.name)
        for _, entry in ipairs(row.entries) do addEntry(menus, menu, entry, player) end
    end
    if stories then
        menus.action(root, KEY .. ".story", text("OfferStory"), nil, function() Debug.offerStory(player) end)
    end
end

return Debug
