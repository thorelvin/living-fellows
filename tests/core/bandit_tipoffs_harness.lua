-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local Life = SC.FactionLife
local checks, hour = 0, 10 * 24
local listing, lookup, registry = {}, {}, {}
local markers, attempts, saves = {}, {}, 0
local canSee, allowWrite = true, true

local function check(value, message)
    checks = checks + 1
    assert(value, "check " .. tostring(checks) .. " failed: " .. tostring(message))
end

local function distance(x1, y1, x2, y2)
    local dx, dy = x1 - x2, y1 - y2
    return math.sqrt(dx * dx + dy * dy)
end

SC.Config = { get = function() return nil end }
SC.GameplayUtil = {
    call = function(target, name, ...)
        if target and type(target[name]) == "function" then
            return target[name](target, ...), true
        end
        return nil, false
    end,
    distance = function(a, b) return distance(a.x, a.y, b.x, b.y) end,
    canSee = function() return canSee end,
    nowMs = function() return hour * 3600000 end,
    text = function(_, fallback) return fallback end,
}
SC.Registry = { byId = function(id) return registry[id] end }
SC.Factions = {
    list = function() return listing end,
    group = function(id) return lookup[id] end,
    isActiveGroup = function(group)
        return group.lifecycle ~= "destroyed" and group.lifecycle ~= "dispersed"
    end,
    memberIsPresent = function(member)
        return member.alive ~= false and member.away == nil and member.departed ~= true
    end,
}

local function symbol(text, x, y)
    return {
        text = text, x = x, y = y,
        getTranslatedText = function(self) return self.text end,
        getWorldX = function(self) return self.x end,
        getWorldY = function(self) return self.y end,
        setUserDefined = function(self, value) self.userDefined = value end,
    }
end

local symbols = {
    getSymbolCount = function() return #markers end,
    getSymbolByIndex = function(_, index) return markers[index + 1] end,
    addTranslatedText = function(_, text, _, x, y)
        attempts[#attempts + 1] = symbol(text, x, y)
        if not allowWrite then return nil end
        local added = symbol(text, x, y)
        markers[#markers + 1] = added
        return added
    end,
    removeSymbol = function(_, target)
        for index, marker in ipairs(markers) do
            if marker == target then table.remove(markers, index) return end
        end
    end,
}
local mapItem, assigned
mapItem = {}
MapItem = {
    getSingleton = function() return mapItem end,
    SaveWorldMap = function() saves = saves + 1 end,
}
ISWorldMap_instance = {
    mapAPI = {
        setMapItem = function(_, value) assigned = value end,
        getSymbolsAPIv2 = function()
            if assigned == mapItem then return symbols end
        end,
    },
}

local function group(id, archetype, x, y, standing, lifecycle, memberData)
    local member = memberData or {}
    member.key, member.role = id .. ":leader", "leader"
    if archetype == "barricaded_household" then
        member.actorId = id .. ":actor"
        registry[member.actorId] = { actor = { x = x, y = y } }
    end
    local value = {
        id = id, name = id, archetype = archetype, discovered = false,
        lifecycle = lifecycle or "settled", standing = standing,
        house = { anchor = { x = x, y = y, z = 0 } }, members = { member },
    }
    listing[#listing + 1], lookup[id] = value, value
    return value
end

local function camp(id, x, y, lifecycle, memberData)
    return group(id, "bandit_camp", x, y, "Hostile", lifecycle, memberData)
end

local home = group("Foster household", "barricaded_household", 1000, 1000, "Wary")
local player = { x = 1000, y = 1000 }
home.life = { rumours = {
    { id = "historic", x = 998, y = 998, shared = true },
    { id = "unverified", x = 1058, y = 1058, shared = false },
} }
local expired = camp("dispersed", 1002, 1000, "dispersed")
camp("destroyed", 1003, 1000, "destroyed")
camp("dead", 1004, 1000, "hostile", { alive = false })
camp("departed", 1005, 1000, "hostile", { departed = true })
camp("away", 1006, 1000, "hostile", { away = {} })
camp("over-limit", 1401, 1000, "hostile")
local old = symbol("[LF] Old note (day 5)", 998, 998)
markers[1] = old

local summary = Life.summary(home)
check(summary.rumoursTotal == 1 and summary.rumoursShared == 1
    and #markers == 1 and saves == 0, "inactive or distant camps create no lead")

local first = camp("living-boundary", 1400, 1000, "hostile", { hibernated = true })
summary = Life.summary(home)
check(summary.rumoursTotal == 2 and summary.rumoursShared == 1
    and #home.life.rumours == 2 and #markers == 1 and not first.discovered,
    "living hibernated camp at 400 tiles exposes only a pending count")
check(not Life.shareRumour(home.id, player) and #attempts == 0, "trust gates the map write")
home.standing = "Tolerated"
check(not Life.shareRumour(home, { x = 1007, y = 1000 }) and #attempts == 0,
    "representative conversation range gates the map write")
canSee = false
check(not Life.shareRumour(home, player) and #attempts == 0, "line of sight gates the map write")
canSee = true

allowWrite = false
local shared, detail = Life.shareRumour(home, player)
check(not shared and detail == "world_map_symbol_add_failed" and first.life == nil
    and #home.life.rumours == 2 and #home.life.events == 0, "failed write leaves no receipt")
local failed = attempts[1]
allowWrite = true
shared, detail = Life.shareRumour(home, player)
local firstNote = markers[2]
local firstError = distance(firstNote.x, firstNote.y, 1400, 1000)
check(shared and detail == "Bandit camp reported"
    and home.life.rumours[2].shared == false, "living tip beats all legacy rumors")
check(firstNote.x == failed.x and firstNote.y == failed.y and firstNote.text == failed.text,
    "retry uses the same marker and wording")
check(firstError >= 8 and firstError <= 20 and firstNote.userDefined == true
    and string.find(firstNote.text, "day 10", 1, true)
    and string.find(firstNote.text, "meters from Foster household", 1, true)
    and not string.find(firstNote.text, "[LF]", 1, true), "map mark has bounded offset and plain details")
check(first.life.banditTipShared and not first.discovered and #home.life.events == 1,
    "share writes a receipt without discovering the camp")
check(markers[1] == old and old.x == 998 and old.y == 998
    and old.text == "[LF] Old note (day 5)", "existing player map mark stays intact")

local secondHome = group("Fields household", "barricaded_household", 999, 1000, "Trusted")
first.house.anchor.x = 1200
check(Life.summary(secondHome).rumoursTotal == 1, "a second household cannot duplicate the camp note")
check(Life.shareRumour(home, player) and #markers == 3
    and home.life.rumours[4].source == "household", "after sharing the camp a real household is reportable")
check(not Life.shareRumour(home, player)
    and Life.summary(home).rumoursShared == Life.summary(home).rumoursTotal,
    "old unverified rumours cannot be shared")

hour = 11 * 24
local retiring = camp("retiring", 1010, 1000, "hostile")
check(Life.summary(home).rumoursShared < Life.summary(home).rumoursTotal,
    "a new living camp reopens the exhausted rumor action")
retiring.lifecycle = "dispersed"
local before = #markers
check(not Life.shareRumour(home, player) and #markers == before and not retiring.life,
    "a camp that disperses before confirmation creates no stale note")
check(not expired.discovered, "ignoring a dispersed camp does not discover it")

home.standing = "Trusted"
local farther = camp("farther", 1160, 1000, "hostile")
local closer = camp("closer", 1100, 1000, "hostile")
check(Life.shareRumour(home, player) and closer.life.banditTipShared and not farther.life,
    "the nearest unreported living camp has priority")
local secondNote = markers[#markers]
local secondError = distance(secondNote.x, secondNote.y, 1100, 1000)
check(secondError >= 8 and secondError < firstError and not closer.discovered,
    "trusted report is more precise without exposing the true location")
check(Life.summary(home).lastRumourUncertainty < 20, "latest precision appears in the summary")
check(Life.shareRumour(home, player) and farther.life.banditTipShared, "other eligible camp remains shareable")

for index = 1, 5 do
    local extra = camp("extra-" .. tostring(index), 1000 + 30 * index, 1000, "hostile")
    check(Life.shareRumour(home, player) and extra.life.banditTipShared, "fresh camp is reported")
end
check(#home.life.rumours == 8 and Life.validate(home)
    and home.life.rumours[1].shared and home.life.rumours[2].source == "legacy",
    "receipt history stays bounded and keeps legacy reports")
check(markers[2] == firstNote and first.life.banditTipShared and not Life.shareRumour(home, player),
    "trimmed history does not permit a duplicate or move the existing map note")
check(saves == #markers - 1, "writes save ordinary annotations exactly once")

local mapCount = #markers
check(Life.addMapAnnotation(firstNote.text, firstNote.x, firstNote.y, nil, true)
    and #markers == mapCount, "same note at the same position is idempotent")
check(Life.addMapAnnotation(firstNote.text, firstNote.x + 1, firstNote.y, nil, true)
    and #markers == mapCount + 1, "same text elsewhere is a distinct note")
check(saves == #markers, "repeat writes do not move previously written notes")

local function present(marker)
    for _, candidate in ipairs(markers) do if candidate == marker then return true end end
    return false
end
local note = first.life.banditTipNote
check(first.life.banditTipHour == 10 * 24 and note and note.text == firstNote.text
    and note.x == firstNote.x and note.y == firstNote.y and Life.validate(first),
    "the camp keeps when and exactly where it was reported")
local twin = table.remove(markers)
table.insert(markers, 1, twin)
check(twin.text == firstNote.text and twin.x == firstNote.x + 1,
    "a same-text note one tile over is listed before the camp's own")
check(Life.forgetBanditTip(first) and first.life.banditTipNote == nil
    and not present(firstNote) and present(twin) and present(old),
    "a departed camp removes only its own tip-off note")
check(Life.forgetBanditTip(first) and present(twin), "forgetting a tip twice changes nothing")
first.life.banditTipNote = { text = 7, x = 1, y = 1 }
check(not Life.validate(first), "a malformed saved tip note is rejected")
first.life.banditTipNote = nil

print("BANDIT_TIPOFFS_PASS checks=" .. tostring(checks))
