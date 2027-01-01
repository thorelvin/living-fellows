-- SPDX-License-Identifier: MIT
-- Authored paper uses the unmodified print-media reader and the player's read set.
require "SCCustody"
require "SCGameplayUtil"
local SC = LivingFellows
local Notes = {}
SC.Notes = Notes

local MARK, PER_PULSE = "LF_AuthoredNote", 32
local PAPER_WIDTH, MARGIN = 560, 30
local looks = {
    handwritten = { font = "SdfCaveat", paper = "paper_wrinkles_1" },
    typed = { font = "SdfRegular", paper = "paper_stains_1" },
}
local definitions, ordered = {}, {}
local storage, ready, cursor = nil, false, 1
local readings, fields, pending = {}, {}, {}

local function validHour(value)
    return SC.StableValue.isFinite(value) and value >= 0
end

local function readHour(key)
    if not storage then return nil end
    local value = readings[key]
    if value == nil then
        local field = fields[key] or storage(key)
        local saved, reason = field.read()
        if reason then return nil, reason end
        if saved ~= nil and not validHour(saved) then return nil, "api_unavailable" end
        value = saved or false
        -- Only cache active definitions. A removed add-on's loose paper can
        -- still be checked against the same world record when sorted.
        if definitions[key] then readings[key] = value end
    end
    return value or nil
end

local function markKey(data)
    local mark = data and data[MARK]
    if type(mark) ~= "table" then return nil end
    if type(mark.owner) ~= "string" or not SC.StableValue.isAddonName(mark.name) then return nil end
    return mark.owner .. ":" .. mark.name
end

local function protected(_, data, ctx)
    if not data or data[MARK] == nil then return false end
    local key = markKey(data)
    if ctx.operation == "authored_note_handover" and key == ctx.allowHeld then return false end
    if ctx.operation == "authored_note_sort" and ready and key and readHour(key) then return false end
    return true
end

SC.Custody.claim {
    name = "authored-note", owner = "SCNotes", marks = { "LF_AuthoredNote" },
    check = protected,
}

SC.GameplayUtil.registerDropGuard("authored-note", SC.Custody.noteProtected)

function Notes.itemMark()
    return MARK
end

function Notes.itemKey(item)
    local _, data = SC.Call.method(item, "getModData")
    return markKey(data)
end

-- Return a private qualified key in a namespace disjoint from full item types.
function Notes.reference(owner, name)
    if not owner or not SC.StableValue.isAddonName(name) then return nil end
    local key = owner .. ":" .. name
    return definitions[key] and key or nil
end

local function stockSkips(item)
    return ItemTag and ItemTag.UNINTERESTING and item:hasTag(ItemTag.UNINTERESTING)
        and Notes.itemKey(item) ~= nil
end

local function inspectSelection(items, playerIndex)
    local player = getSpecificPlayer(playerIndex)
    local menu = ISInventoryPaneContextMenu
    if not player or player:isAsleep() or player:tooDarkToRead() then return end
    for _, item in ipairs(ISInventoryPane.getActualUniqueItems(items)) do
        if stockSkips(item) then
            local canRead = not player:hasTrait(CharacterTrait.ILLITERATE) or item:hasTag(ItemTag.PICTUREBOOK)
                or item:hasTag(ItemTag.PICTURE)
            local book = SkillBook and SkillBook[item:getSkillTrained()]
            if canRead and (not book or item:getLvlSkillTrained() <= player:getPerkLevel(book.perk) + 1) then
                menu.readItem(item, playerIndex)
            end
        else
            menu.onLiteratureItems({ item }, playerIndex)
        end
    end
end

-- Stock Inspect is already present for printMedia. Its shared click handler
-- skips stock blank paper, even after the paper has acquired a printed page.
-- Use its own single-item reader for authored copies only.
function Notes.routeInspect(context)
    local menu = ISInventoryPaneContextMenu
    if not menu or not ISInventoryPane then return end
    for _, option in ipairs(context.options or {}) do
        if not option.notAvailable and option.onSelect == menu.onLiteratureItems then
            for _, item in ipairs(ISInventoryPane.getActualUniqueItems(option.target)) do
                if stockSkips(item) then
                    option.onSelect = inspectSelection
                    return
                end
            end
        end
    end
end

local function encodeId(key)
    -- Hex keeps the whole qualified key, including the owner/name separator.
    local escaped = {}
    for i = 1, #key do escaped[i] = string.format("%02x", string.byte(key, i)) end
    return "LFNote_" .. table.concat(escaped)
end

local function makeItem(kind)
    if type(instanceItem) ~= "function" then return nil end
    local okay, item = pcall(instanceItem, kind)
    if not okay or not item or select(2, SC.Call.method(item, "getFullType")) ~= kind
        or select(2, SC.Call.method(item, "getCategory")) ~= "Literature"
        or select(2, SC.Call.method(item, "canBeWrite")) ~= false then return nil end
    local known, container = SC.Call.method(item, "getContainer")
    if known and not container then return item end
end

-- Both strings are split or substituted by the stock reader. Keep the plain
-- text intact and substitute only the rich page's actual delimiters.
-- Construct Unicode code units at runtime. Kahlua's lexer narrows source
-- literals, whereas its string library and the Java UI keep UTF-16 units.
local paperDelimiters = { ["<"] = string.char(8249), [">"] = string.char(8250), ["^"] = string.char(710) }

local function paperText(value)
    return (string.gsub(value, "[<>^]", paperDelimiters))
end

local function formatText(value)
    return (string.gsub(value, "%%", "%%%%"))
end

local function readable(value, body)
    if not value or string.find(value, "<br>", 1, true) or string.find(value, "<BR>", 1, true)
        or body and string.find(value, "\\n", 1, true) then return false end
    if type(getText) == "function" then
        local okay, shown = pcall(getText, formatText(value))
        return okay and shown == value
    end
    return true
end

function Notes.define(owner, definition)
    if #ordered >= 256 then return false, "note_limit_reached", "name", "exceeds the world limit of 256 notes" end
    local title = SC.AddonText.resolve(definition.title, 80)
    local body = SC.AddonText.resolve(definition.text, 3000, false, true)
    if not readable(title) then
        return false, "note_invalid", "title", "cannot be displayed literally by the print-media reader"
    end
    if not readable(body, true) then
        return false, "note_invalid", "text", "cannot be displayed literally by the print-media reader"
    end
    if not makeItem(definition.item) then
        return false, "note_invalid", "item", "must be an installed literature item that cannot be written in"
    end
    local key = owner .. ":" .. definition.name
    local entry = { key = key, id = encodeId(key), owner = owner, name = definition.name,
        title = title, text = body, look = definition.look, item = definition.item }
    definitions[key], ordered[#ordered + 1] = entry, entry
    return true
end

-- Kahlua strings index UTF-16 code units. Keep surrogate pairs together
-- when an unbroken word must be split at the edge of the paper.
local function nextUnit(value, index)
    local code = string.byte(value, index)
    return index + ((code >= 0xD800 and code <= 0xDBFF) and 2 or 1)
end

local function wrap(value, manager, font, scale, lines)
    local limit = (PAPER_WIDTH - 2 * MARGIN) / scale
    for paragraph in string.gmatch(value .. "\n", "([^\n]*)\n") do
        local start, index, space = 1, 1, nil
        while index <= #paragraph do
            local following = nextUnit(paragraph, index)
            local width = manager:MeasureStringX(font, string.sub(paragraph, start, following - 1))
            if width > limit and index > start then
                local stop = space or (index - 1)
                lines[#lines + 1] = string.sub(paragraph, start, stop)
                start, space = stop + 1, nil
                index = start
            else
                if string.sub(paragraph, index, index) == " " then space = index end
                index = following
            end
        end
        lines[#lines + 1] = string.sub(paragraph, start)
    end
end

local function picture(entry)
    local look = looks[entry.look]
    local manager, font = getTextManager(), UIFont.FromString(look.font)
    local titleScale, bodyScale = 0.70, 0.53
    local title, body = {}, {}
    wrap(paperText(entry.title), manager, font, titleScale, title)
    wrap(paperText(string.gsub(entry.text, "\r\n", "\n")), manager, font, bodyScale, body)
    local fontHeight = manager:getFontHeight(font)
    local bodyY = MARGIN + math.ceil(#title * fontHeight * titleScale) + 16
    local height = math.max(640, bodyY + math.ceil(#body * fontHeight * bodyScale) + MARGIN)
    local function block(lines, y, scale)
        return "<type:text,x:" .. MARGIN .. ",y:" .. y .. ",font:" .. look.font
            .. ",scaleX:" .. scale .. ",scaleY:" .. scale .. ",r:0.12,g:0.10,b:0.08>"
            .. table.concat(lines, "^")
    end
    local size = ",width:" .. PAPER_WIDTH .. ",height:" .. height
    return "<type:parent" .. size .. ">"
        .. "<type:texture" .. size .. ",r:0.94,g:0.90,b:0.79>"
        .. "<type:texture" .. size .. ",a:0.55,texture:media/textures/printMedia/NewspaperPics/" .. look.paper .. ".png>"
        .. block(title, MARGIN, titleScale) .. block(body, bodyY, bodyScale)
end

-- One paper with its own words, for LF's own stories: nothing is registered
-- and no reading is kept. Text that the reader can't show gives nil.
function Notes.compose(paper)
    if not readable(paper.title) or not readable(paper.text, true) or not looks[paper.look] then return nil end
    local item = makeItem(paper.item)
    local okay, info = pcall(picture, paper)
    local _, data = SC.Call.method(item, "getModData")
    if not item or not okay or type(data) ~= "table" then return nil end
    data.printMedia = { id = encodeId("living-fellows:" .. paper.title), title = formatText(paper.title),
        text = formatText(paper.text), info = formatText(info) }
    data.literatureTitle = nil
    if not SC.Call.method(item, "setName", paper.title) or not SC.Call.method(item, "setCustomName", true) then return nil end
    return item
end

function Notes.createKey(key)
    local entry = definitions[key]
    if not ready or not entry then return nil, "note_not_ready" end
    local item = makeItem(entry.item)
    if not item then return nil, "note_not_ready" end
    local printMedia = entry.printMedia
    if not printMedia then
        local okay, info = pcall(picture, entry)
        if not okay then return nil, "note_not_ready" end
        printMedia = { id = entry.id, title = formatText(entry.title),
            text = formatText(entry.text), info = formatText(info) }
        entry.printMedia = printMedia
    end
    local _, data = SC.Call.method(item, "getModData")
    if type(data) ~= "table" then return nil, "note_not_ready" end
    -- Each copy owns its own mod data. Stock OnCreate has already run.
    data.printMedia = { id = printMedia.id, title = printMedia.title, text = printMedia.text, info = printMedia.info }
    data[MARK] = { owner = entry.owner, name = entry.name }
    data.literatureTitle = nil
    if not SC.Call.method(item, "setName", entry.title)
        or not SC.Call.method(item, "setCustomName", true) then return nil, "note_not_ready" end
    return item
end

function Notes.bindHost(field)
    storage = field
    for _, entry in ipairs(ordered) do fields[entry.key] = field(entry.key) end
end

function Notes.start()
    ready = true
end

function Notes.hasDefinitions()
    return #ordered > 0
end

function Notes.readAt(key)
    if not ready then return nil end
    local hour, reason = readHour(key)
    return hour, reason and "api_unavailable" or nil
end

function Notes.pulse()
    if not ready or not storage or #ordered == 0 then return end
    local player = getSpecificPlayer(0)
    if not player then return end
    local now = getGameTime():getWorldAgeHours()
    if not validHour(now) then return end
    for _ = 1, math.min(PER_PULSE, #ordered) do
        local entry = ordered[cursor]
        cursor = cursor == #ordered and 1 or cursor + 1
        local hour, reason = readHour(entry.key)
        if not hour and not reason then
            local observed = pending[entry.key]
            if not observed and select(2, SC.Call.method(player, "isPrintMediaRead", entry.id)) == true then
                observed = now
                pending[entry.key] = observed
            end
            if observed and fields[entry.key].write(observed) then
                readings[entry.key], pending[entry.key] = observed, nil
                SC.Lifecycle.publishNoteRead(entry.owner, entry.name, observed)
            end
        end
    end
end

function Notes.reset()
    readings, pending, ready, cursor = {}, {}, false, 1
end

return Notes
