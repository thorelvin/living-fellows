-- SPDX-License-Identifier: MIT

local SC = LivingFellows
local API, Host, Definition = SC.API, SC.ApiHost, SC.FolkDefinition

local logs, callbacks = {}, 0
print = function(line) logs[#logs + 1] = line end

local function addOn(id, api)
    return assert(API.addon { id = id, name = id, version = "0.1", api = api or "1.2" })
end

local function simple(name)
    return {
        name = name,
        identity = { forename = "Rowan", surname = "Vale", gender = "female", outfit = "Tourist" },
        where = { rooms = { "GARAGE" } },
        moves = "post",
    }
end

local function refuse(handle, definition, expected)
    local okay, reason = handle.folk.define(definition)
    assert(okay == false and reason == expected, "expected " .. expected .. ", received " .. tostring(reason))
end

assert(API.version == "1.2", "Folk uses the existing API 1.2 version")
local zeta = addOn("zeta.folk")
local alpha = addOn("alpha.folk", "1.1")
assert(type(alpha.folk) == "table" and type(alpha.folk.define) == "function", "Folk requires the approved public handle")
assert(type(alpha.trips.search) == "function", "Search and Folk registration are separate")

local invalid = "folk_definition_invalid"
refuse(alpha, false, invalid)
refuse(alpha, setmetatable(simple("meta"), {}), invalid)
for _, name in ipairs({ "", "Upper", "!bang", "prefix:short", string.rep("x", 48) }) do
    refuse(alpha, simple(name), invalid)
end
local function reject(field, value)
    local definition = simple("refused")
    definition[field] = value
    refuse(alpha, definition, invalid)
end
reject("extra", true)
reject("identity", {})
reject("identity", { forename = " ", surname = "Vale", gender = "female", outfit = "Tourist" })
reject("identity", { forename = "Rowan", surname = string.rep("x", 49), gender = "female", outfit = "Tourist" })
reject("identity", { forename = "Rowan", surname = "Vale", gender = "unknown", outfit = "Tourist" })
reject("identity", { forename = "Rowan", surname = "Vale", gender = "male", outfit = string.rep("x", 161) })
reject("identity", { forename = "Rowan", surname = "Vale", gender = "male", outfit = "Tourist",
    extras = { "Base.Hat", [3] = "Base.Jacket" } })
reject("where", { rooms = {}, landmark = false })
reject("where", { rooms = {} })
reject("where", { rooms = { [2] = "garage" } })
reject("where", { rooms = { "garage" }, roomContains = { "garage" } })
reject("where", { roomContains = { " " } })
reject("where", { rooms = { string.rep("x", 161) } })
local tooManyRooms = {}
for index = 1, 17 do tooManyRooms[index] = "room" .. index end
reject("where", { rooms = tooManyRooms })
reject("moves", "roadside")
reject("moves", "landmark")
for _, day in ipairs({ -1, 0.5, "3", math.huge, -math.huge, 0 / 0 }) do reject("firstDay", day) end
reject("kit", { "Base.Hat", "Base.Hat" })
reject("kit", { "tag:Base.Hat" })
local tooMuchKit = {}
for index = 1, 9 do tooMuchKit[index] = "Base.Kit" .. index end
reject("kit", tooMuchKit)
reject("voice", "common")
reject("canRecruit", true)
reject("lines", { greet = {} })
reject("lines", { greet = { string.rep("x", 190) } })
reject("lines", { greet = { "first", "second", "third", "fourth", "fifth" } })
reject("lines", { [".greet"] = { "Hello." } })
local moreBeats = {}
for index = 1, 17 do moreBeats["beat" .. index] = { "Hello." } end
reject("lines", moreBeats)
reject("menu", { { id = "choice", label = "Choose" } })
reject("menu", { { id = "choice", label = "Choose", choose = function() end, enabled = true } })
reject("menu", { { id = "choice", label = "x" .. string.char(9), choose = function() end } })
local duplicate = { id = "choice", label = "Choose", choose = function() end }
reject("menu", { duplicate, duplicate })
local tooMuchMenu = {}
for index = 1, 9 do
    tooMuchMenu[index] = { id = "menu" .. index, label = "Choose", choose = function() end }
end
reject("menu", tooMuchMenu)

local function enabled()
    callbacks = callbacks + 1
    return true
end

local function choose()
    callbacks = callbacks + 1
    return { stage = "traded" }
end

local function recruit()
    callbacks = callbacks + 1
    return true
end

local accent, supplementary = string.char(201), string.char(55357, 56832)
local badName = simple("bad-name").identity
badName.forename = string.rep("x", 47) .. accent
reject("identity", badName)
badName.forename = string.char(55357)
reject("identity", badName)
reject("menu", { { id = "choice", label = string.rep("x", 45) .. supplementary, choose = choose } })
reject("lines", { greet = { accent } })
local name, label = accent .. "lodie", string.rep("x", 44) .. supplementary
local original = simple("rowan")
original.identity.surname = name
original.identity.extras = { "Base.Hat" }
original.firstDay = 3
original.kit = { "Base.Cigarettes" }
original.voice = "caring"
original.lines = { greet = { "Hello there." }, deal = { "A fair swap." } }
original.menu = { { id = "trade", label = label, enabled = enabled, choose = choose } }
original.canRecruit = recruit
assert(alpha.folk.define(original), "printable identity and label accept the UTF-8 limit")
refuse(alpha, original, "folk_name_taken")
original.name, original.voice, original.moves, original.firstDay = "different", "brave", "pace", 2
original.identity.forename, original.identity.extras[1], original.where.rooms[1] = "Different", "Base.Coat", "shed"
original.kit[1], original.lines.deal[1], original.menu[1].label = "Base.Hammer", "Different line.", "Different label"
original.menu[1].enabled, original.menu[1].choose, original.canRecruit = nil, function() end, nil

local paced = simple(string.rep("x", 47))
paced.where, paced.moves, paced.firstDay = { roomContains = { "GREENHOUSE" } }, "pace", 0
assert(alpha.folk.define(paced))
for _, style in ipairs({ "landmark", "roadside" }) do
    local outbound = simple(style)
    outbound.where, outbound.moves = { [style] = true }, style
    assert(alpha.folk.define(outbound))
end
for index = 1, 32 do assert(zeta.folk.define(simple("folk-" .. index))) end
refuse(zeta, simple("folk-33"), "folk_limit_reached")

for index = 1, 16 do
    assert(zeta.trips.search { name = "trip-" .. index, label = "Collect supplies", items = { "Base.Cigarettes" } })
end
local okay, reason = zeta.trips.search { name = "trip-17", label = "Collect supplies", items = { "Base.Cigarettes" } }
assert(okay == false and reason == "trip_limit_reached", "U2 does not change the Search limit")

local bound, byId = {}, {}
assert(callbacks == 0 and #bound == 0, "collection neither invokes callbacks nor binds a Folk")
Host.bindSearch(function() return true end)
Host.bindFolk(function(record, row)
    assert(type(record.id) == "string" and row.id == record.id .. ":" .. row.name)
    if #bound >= 32 then return false, "folk_limit_reached" end
    bound[#bound + 1], byId[row.id] = row, row
    return true
end)
assert(Host.seal())
assert(#bound == 32 and bound[1].id == "alpha.folk:rowan" and bound[5].id == "zeta.folk:folk-1"
    and bound[32].id == "zeta.folk:folk-28" and byId["zeta.folk:folk-29"] == nil,
    "definitions bind in add-on ID and declaration order up to the global limit")
assert(callbacks == 0, "binding the definition does not invoke author callbacks")
local row = assert(byId["alpha.folk:rowan"])
assert(row.identity.forename == "Rowan" and row.identity.surname == name and row.identity.extras[1] == "Base.Hat" and row.where.rooms[1] == "garage"
    and row.firstDay == 3 and row.kit[1] == "Base.Cigarettes" and row.voice == "caring" and row.moves == "post"
    and row.lines.deal[1] == "A fair swap." and row.menu[1].label == label
    and row.menu[1].enabled == enabled and row.menu[1].choose == choose and row.canRecruit == recruit,
    "nested inputs are defensively copied while approved callbacks retain their function identity")
assert(bound[2].where.roomContains[1] == "greenhouse" and bound[2].firstDay == 0
    and bound[2].voice == "practical" and #bound[2].kit == 0 and #bound[2].menu == 0
    and bound[2].canRecruit == nil and #bound[2].identity.extras == 0
    and bound[3].where.landmark == true and bound[4].where.roadside == true,
    "omitted fields and the other three movement styles have the approved normalized shape")
for _ in pairs(bound[2].lines) do error("omitted lines should default to an empty table") end
refuse(alpha, simple("late"), "api_sealed")
refuse(alpha, false, "api_sealed")

local support = {}
Host.appendSupportSummary(support)
local report, console = table.concat(support, "\n"), table.concat(logs, "\n")
assert(report:find("API Folk alpha.folk: 4 bound of 4", 1, true)
    and report:find("API Folk zeta.folk: 28 bound of 32", 1, true)
    and report:find("zeta.folk:folk-32 (folk_limit_reached)", 1, true)
    and console:find("Folk bound", 1, true), "bind outcomes appear in diagnostics")

local stage = string.rep("x", 62) .. accent
assert(SC.FolkDefinition.choiceResult({ stage = stage }).stage == stage)
assert(not SC.FolkDefinition.choiceResult({ stage = stage .. "x" }), "stage limit counts UTF-8 bytes")

local function badResult(value)
    local result, why = Definition.choiceResult(value, row.lines)
    assert(result == nil and why == "folk_choice_invalid", "invalid Folk choice result must be refused")
end

badResult(false)
badResult({ speak = "deal" })
badResult({ say = "missing" })
badResult({ say = 2 })
badResult({ stage = " " })
badResult({ stage = string.rep("x", 65) })
badResult({ ask = { [2] = "Base.Hat" } })
badResult({ give = tooMuchKit })
badResult({ give = setmetatable({ "Base.Hat" }, {}) })
local declined, declinedReason = Definition.choiceResult(nil, row.lines)
assert(declined == nil and declinedReason == nil, "nil declines without reporting malformed data")
local request = { say = "deal", stage = "traded", ask = { "Base.Hat", "Base.Hat" }, give = { "Base.Hammer" } }
local copied = assert(Definition.choiceResult(request, row.lines))
request.ask[1], request.stage = "Base.Saw", "replaced"
assert(copied.ask[1] == "Base.Hat" and copied.ask[2] == "Base.Hat" and copied.give[1] == "Base.Hammer"
    and copied.stage == "traded" and copied.say == "deal",
    "results are copied, and duplicate trade item types still request distinct items")

SC_TEST_REPORT = "API_FOLK_REGISTRATION_PASS registered=32 requested=36 copied=true callbacks_unrun=true"
