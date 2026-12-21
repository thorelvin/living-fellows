-- SPDX-License-Identifier: MIT
-- Small helpers the Strange Folk encounter modules share. Each module keeps
-- its own one-line wrapper (actorFor, story, near, ...) that calls these, so
-- a module that needs a different rule simply keeps its own version. The
-- wrappers look the kit up when they run, so load order does not matter.

local SC = LivingFellows
SC.OddballKit = SC.OddballKit or {}
local Kit = SC.OddballKit
local function U() return SC.GameplayUtil end

local function memberRecord(group, index)
    local member = group and group.members and group.members[index or 1]
    return member and member.actorId and SC.Registry and SC.Registry.byId(member.actorId) or nil
end

-- The actor of the group's member at index (the first by default) while the
-- game still holds it valid.
function Kit.actor(group, index)
    local record = memberRecord(group, index)
    return record and record.actor and U().isValidActor(record.actor) and record.actor or nil
end

-- The same member's actor when it is also alive.
function Kit.livingActor(group, index)
    local record = memberRecord(group, index)
    local actor = record and record.actor
    return actor and U().isValidActor(actor) and not U().isDead(actor) and actor or nil
end

-- Whatever actor the registry holds for that member, valid or not.
function Kit.recordActor(group, index)
    local record = memberRecord(group, index)
    return record and record.actor or nil
end

-- True when the player stands within radius tiles of the actor and can see it.
function Kit.seenWithin(actor, player, radius)
    return actor and player and U().distance(actor, player) <= radius
        and U().canSee(player, actor) == true
end

-- The group's story when it belongs to encounter id, with its stage set to
-- stage when it has none yet.
function Kit.story(group, id, stage)
    local value = type(group) == "table" and group.oddball or nil
    if type(value) ~= "table" or value.id ~= id then return nil end
    if stage ~= nil then value.stage = value.stage or stage end
    return value
end

-- The first item the actor carries, searched to limit items and depth
-- levels, whose full type is kind. Prefer the worn instance if it really
-- belongs to this inventory, while still accepting unworn authored gear.
function Kit.itemOfType(actor, kind, limit, depth, slot)
    local utility = U()
    local inventory = actor and utility.inventory(actor)
    local worn = inventory and slot and select(1, utility.call(actor, "getWornItem", slot))
    local preferred = worn and utility.itemType(worn) == kind and worn or nil
    local fallback
    for _, item in ipairs(inventory and utility.inventoryItemsDeep(inventory, limit, depth) or {}) do
        if utility.itemType(item) == kind then
            if not preferred or item == preferred then return item end
            fallback = fallback or item
        end
    end
    return fallback
end

-- The same search, for the first item where predicate(itemType, item) holds.
function Kit.itemWhere(actor, predicate, limit, depth)
    local inventory = actor and U().inventory(actor)
    for _, item in ipairs(inventory and U().inventoryItemsDeep(inventory, limit, depth) or {}) do
        if predicate(U().itemType(item), item) then return item end
    end
    return nil
end

-- Only remove the reward itself from its worn slot. If the inventory
-- transaction rolls back, put the still-owned item back before returning.
function Kit.transferWornItem(actor, slot, source, destination, item)
    if not slot then return false, "worn_slot_unavailable" end
    local utility = U()
    local worn, checked = utility.call(actor, "getWornItem", slot)
    if not checked then return false, "worn_slot_unavailable" end
    if worn ~= item then return utility.transferItemVerified(source, destination, item) end

    utility.call(actor, "setWornItem", slot, nil)
    local remaining, readBack = utility.call(actor, "getWornItem", slot)
    if not readBack or remaining ~= nil then return false, "worn_item_release_failed" end
    local moved, reason = utility.transferItemVerified(source, destination, item)
    if not moved and utility.inventoryContains(source, item) then
        utility.call(actor, "setWornItem", slot, item)
        if select(1, utility.call(actor, "getWornItem", slot)) ~= item then
            reason = "worn_item_restore_failed"
        end
    end
    utility.call(actor, "resetModelNextFrame")
    return moved, reason
end

-- The next entry of a line pool, in turn; the story remembers its place.
function Kit.nextLine(list, value, pool)
    local index = tonumber(value.lines[pool]) or 0
    if index ~= index or index < 0 or index % 1 ~= 0 then index = 0 end
    index = index % #list + 1
    value.lines[pool] = index
    return list[index]
end

-- Resolve a plain line or a pair with a named or positional clean twin.
function Kit.lineText(entry)
    if type(entry) ~= "table" then return entry end
    local utility = U()
    if utility and utility.config and utility.config("profanityEnabled") == false then
        return entry.clean or entry[2] or entry[1]
    end
    return entry[1]
end

-- Voice memory has 64 rows for the whole save and never frees one, so only a
-- recruited speaker may take a row. Encounter scenes rotate their own lines.
-- Read existing command state only: speaking must not create it.
local function recruitedSpeaker(actor)
    local commands = SC.Commands
    local state = commands and type(commands.peekExisting) == "function"
        and commands.peekExisting(actor) or nil
    return type(state) == "table" and state.recruited == true and state.factionId == nil
end

SC.Oddballs = SC.Oddballs or {}

-- Direct contact makes the encounter visible. Faction-backed contact also
-- records the day and nearest street, including on later contacts.
function SC.Oddballs.markMet(group, how, actor)
    local discovered = type(group) == "table" and group.discovered == true
    local met, reason
    if how == "direct" then
        group.discovered = true
        met = true
    elseif how == "faction" and SC.Factions then
        met, reason = SC.Factions.markDiscovered(group.id)
    else
        return false
    end
    local lifecycle = SC.Lifecycle
    if met == true and not discovered and group.discovered == true and lifecycle
        and lifecycle.has("folk.met") and type(group.oddball) == "table" then
        local folk = lifecycle.folkEventId(group.oddball.id)
        if folk then
            local person
            if folk ~= "builtin" and actor and SC.PeopleStrangers then
                local id = SC.Registry.idOf(actor)
                local record = id and SC.Registry.byId(id)
                local _, definition = SC.PeopleStrangers.source(record)
                if record and record.actor == actor and record.factionId == group.id and definition == folk then person = id end
            end
            lifecycle.notify("folk.met", { folk = folk }, { person = person })
        end
    end
    if reason ~= nil then return met, reason end
    return met
end

function SC.Oddballs.say(actor, entry, options)
    if type(options) ~= "table" then return false, "invalid_folk_speech_topic" end
    local id, beat = options.id, options.beat
    if type(id) ~= "string" or id == "" or type(beat) ~= "string" or beat == "" then
        return false, "invalid_folk_speech_topic"
    end
    local dialogue = SC.Dialogue
    if not dialogue or type(dialogue.emitResolved) ~= "function" then
        return false, "folk_dialogue_unavailable"
    end
    return dialogue.emitResolved(actor, "folk." .. id .. "." .. beat,
        Kit.lineText(entry), { folkLine = recruitedSpeaker(actor) })
end

-- A saved number that may have come back as text.
function Kit.number(value)
    if type(value) == "number" then return value end
    if type(value) == "string" then return tonumber(value) end
    return nil
end

-- The native chamber is separate from the tube or inserted magazine. Take a
-- total round count so the authored supply stays the same when chambering one.
function Kit.loadFirearm(weapon, rounds)
    local utility = U()
    local capacity = Kit.number(utility.call(weapon, "getMaxAmmo"))
    if capacity then
        local magazine = utility.call(weapon, "getMagazineType")
        if magazine and tostring(magazine) ~= "" then
            utility.call(weapon, "setContainsClip", true)
        end
        if rounds > 0 and utility.call(weapon, "haveChamber") == true then
            utility.call(weapon, "setRoundChambered", true)
            rounds = rounds - 1
        end
        rounds = math.min(capacity, rounds)
    end
    utility.call(weapon, "setCurrentAmmoCount", rounds)
end

-- Stock the initial reserve with loose rounds the normal reload path accepts.
-- A retry keeps rounds already added during setup.
function Kit.stockAmmunition(inventory, kind, count)
    local utility = U()
    local stocked = 0
    for _, item in ipairs(utility.inventoryItemsDeep(inventory, 160, 8)) do
        if utility.itemType(item) == kind then stocked = stocked + 1 end
    end
    for _ = stocked + 1, count do
        if not utility.addItem(inventory, kind) then return false end
    end
    return true
end

-- The game's world age in hours, or nil before the clock exists.
function Kit.ageHours()
    local time = type(getGameTime) == "function" and getGameTime() or nil
    return tonumber(time and select(1, U().call(time, "getWorldAgeHours")))
end

return Kit
