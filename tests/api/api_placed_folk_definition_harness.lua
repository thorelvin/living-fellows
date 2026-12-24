-- SPDX-License-Identifier: MIT
-- API 1.4 placed Folk (0.27.467): lf.folk.define where = { at, radius }, and
-- the protect and clear options. The define-time checks and their paths, the
-- 1.4 gate, the copy into Living Fellows' Folk template, the map check when
-- the Folk binds, and the movement style's home post (real SCAddonFolk).
local SC = LivingFellows
local API, Host = SC.API, SC.ApiHost

local logs = {}
print = function(line) logs[#logs + 1] = line end
local passed = 0
local function check(value, message)
    assert(value, message)
    passed = passed + 1
end

check(Host.preview("1.4"), "the 1.4 preview opens before the first add-on")
local old = assert(API.addon { id = "old.home", name = "Old", version = "1", api = "1.3" })
local new = assert(API.addon { id = "new.home", name = "New", version = "1", api = "1.4" })

local function placed(name, fields, where)
    local definition = {
        name = name,
        identity = { forename = "Lowell", surname = "Embry", gender = "male" },
        appearance = { outfit = "Tourist" },
        where = where or { at = { x = 10, y = 20, z = 0 } },
        moves = "post",
    }
    for key, value in pairs(fields or {}) do definition[key] = value end
    return definition
end

local function refuse(handle, definition, path, label)
    local okay, reason, field = handle.folk.define(definition)
    check(okay == false and reason == "folk_definition_invalid" and field == path,
        (label or path) .. ": expected folk_definition_invalid at " .. tostring(path) .. ", got "
            .. tostring(okay) .. " " .. tostring(reason) .. " at " .. tostring(field))
end

-- API 1.4 only.
refuse(old, placed("a"), "where.at", "1.3 where.at")
refuse(old, placed("b", { protect = "room" }, { rooms = { "garage" } }), "protect", "1.3 protect")
refuse(old, placed("c", { clear = 10 }, { rooms = { "garage" } }), "clear", "1.3 clear")

-- One placement selector; radius belongs to at.
refuse(new, placed("d", nil, { at = { x = 1, y = 2, z = 0 }, rooms = { "garage" } }), "where", "at and rooms")
refuse(new, placed("e", nil, { at = { x = 1, y = 2, z = 0 }, landmark = true }), "where", "at and landmark")
refuse(new, placed("f", nil, { radius = 5 }), "where", "radius alone")
refuse(new, placed("g", nil, { rooms = { "garage" }, radius = 5 }), "where.radius", "radius without at")
refuse(new, placed("g2", nil, { at = { x = 1, y = 2, z = 0 }, height = 3 }), "where.height", "unknown where field")

-- at: named whole x, y and z on the map's range.
refuse(new, placed("h", nil, { at = 5 }), "where.at", "number at")
refuse(new, placed("i", nil, { at = { 1, 2, 0 } }), "where.at", "positional at")
refuse(new, placed("j", nil, { at = { x = 1, y = 2, z = 0, w = 1 } }), "where.at.w", "unknown at field")
refuse(new, placed("j2", nil, { at = setmetatable({ x = 1, y = 2, z = 0 }, {}) }), "where.at", "metatable at")
refuse(new, placed("k", nil, { at = { x = 1.5, y = 2, z = 0 } }), "where.at.x", "fractional x")
refuse(new, placed("l", nil, { at = { x = 1000001, y = 2, z = 0 } }), "where.at.x", "x out of range")
refuse(new, placed("m", nil, { at = { x = 1, y = "2", z = 0 } }), "where.at.y", "text y")
refuse(new, placed("n", nil, { at = { x = 1, y = 0 / 0, z = 0 } }), "where.at.y", "NaN y")
refuse(new, placed("o", nil, { at = { x = 1, y = 2 } }), "where.at.z", "missing z")
refuse(new, placed("p", nil, { at = { x = 1, y = 2, z = 32 } }), "where.at.z", "z 32")
refuse(new, placed("p2", nil, { at = { x = 1, y = 2, z = -33 } }), "where.at.z", "z -33")

-- radius: whole squares 1 to 30.
for _, radius in ipairs({ 0, 31, 2.5, "5", -1, math.huge }) do
    refuse(new, placed("q", nil, { at = { x = 1, y = 2, z = 0 }, radius = radius }), "where.radius",
        "radius " .. tostring(radius))
end

-- Moves: post or pace.
refuse(new, placed("r", { moves = "landmark" }), "where.at", "landmark with at")
refuse(new, placed("s", { moves = "roadside" }), "where.at", "roadside with at")

-- protect and clear need where.at.
refuse(new, placed("t", { protect = "room" }, { rooms = { "garage" } }), "protect", "protect without at")
refuse(new, placed("u", { clear = 10 }, { rooms = { "garage" } }), "clear", "clear without at")
for _, value in ipairs({ "house", true, 1, "Room" }) do
    refuse(new, placed("v", { protect = value }), "protect", "protect " .. tostring(value))
end
for _, value in ipairs({ 0, 31, 0.5, "10", 0 / 0, true }) do
    refuse(new, placed("w", { clear = value }), "clear", "clear " .. tostring(value))
end

-- Route style (0.27.468): moves = "route" with route = { points, hours }.
local function round(points, hours)
    return { points = points, hours = hours }
end
local twoPoints = { { x = 10, y = 20, z = 0 }, { x = 14, y = 20, z = 0 } }
local function routed(name, route, where, extra)
    local fields = { moves = "route", route = route }
    for key, value in pairs(extra or {}) do fields[key] = value end
    return placed(name, fields, where)
end
refuse(old, routed("ra", round(twoPoints), { rooms = { "garage" } }), "moves", "1.3 moves route")
refuse(old, placed("rb", { route = round(twoPoints) }, { rooms = { "garage" } }), "route", "1.3 route field")
refuse(new, routed("rc", round(twoPoints), { rooms = { "garage" } }), "moves", "route without where.at")
refuse(new, routed("rd", nil), "route", "moves route without route")
check(logs[#logs] and logs[#logs]:find('new.home: route is needed with moves = "route"', 1, true),
    "and the log says the route is needed: " .. tostring(logs[#logs]))
refuse(new, placed("re", { route = round(twoPoints) }), "route", "route with post")
refuse(new, routed("rf", 5), "route", "route not a table")
refuse(new, routed("rg", { points = twoPoints, loop = true }), "route.loop", "unknown route field")
refuse(new, routed("rh", { hours = { from = 1, to = 2 } }), "route.points", "no points")
refuse(new, routed("ri", round({ { x = 10, y = 20, z = 0 } })), "route.points", "one point")
local many = {}
for index = 1, 17 do many[index] = { x = 10, y = 20, z = 0 } end
refuse(new, routed("rj", round(many)), "route.points", "17 points")
refuse(new, routed("rk", round({ 5, { x = 10, y = 20, z = 0 } })), "route.points[1]", "number point")
refuse(new, routed("rl", round({ { x = 10, y = 20, z = 0, speed = 2 }, twoPoints[2] })),
    "route.points[1].speed", "unknown point field")
refuse(new, routed("rm", round({ twoPoints[1], { x = 10.5, y = 20, z = 0 } })), "route.points[2].x", "fractional x")
refuse(new, routed("rn", round({ twoPoints[1], { x = 10, y = 20 } })), "route.points[2].z", "missing z")
refuse(new, routed("ro", round({ twoPoints[1], { x = 10, y = 20, z = 32 } })), "route.points[2].z", "z 32")
refuse(new, routed("rp", round({ twoPoints[1], { x = 31, y = 20, z = 0 } })), "route.points[2]",
    "a point past the default radius 20")
refuse(new, routed("rq", round({ twoPoints[1], { x = 13, y = 24, z = 0 } }), { at = { x = 10, y = 20, z = 0 }, radius = 4 }),
    "route.points[2]", "a point past radius 4 (3, 4 away is 5)")
for _, wait in ipairs({ -1, 601, "5", 0 / 0, true }) do
    refuse(new, routed("rr", round({ twoPoints[1], { x = 14, y = 20, z = 0, wait = wait } })),
        "route.points[2].wait", "wait " .. tostring(wait))
end
for _, emote in ipairs({ 5, "wave hi", "", "wave_hi", string.rep("a", 33) }) do
    refuse(new, routed("rs", round({ twoPoints[1], { x = 14, y = 20, z = 0, emote = emote } })),
        "route.points[2].emote", "emote " .. tostring(emote))
end
for _, say in ipairs({ "", "   ", 5, string.rep("a", 190) }) do
    refuse(new, routed("rt", round({ { x = 10, y = 20, z = 0, say = say }, twoPoints[2] })),
        "route.points[1].say", "say " .. tostring(say):sub(1, 10))
end
refuse(new, routed("ru", round(twoPoints, 8)), "route.hours", "hours not a table")
refuse(new, routed("rv", round(twoPoints, { from = 24, to = 6 })), "route.hours.from", "from 24")
refuse(new, routed("rw", round(twoPoints, { from = 8, to = 1.5 })), "route.hours.to", "to 1.5")
refuse(new, routed("rx", round(twoPoints, { from = 8 })), "route.hours.to", "missing to")
refuse(new, routed("ry", round(twoPoints, { from = 7, to = 7 })), "route.hours", "from equals to")
refuse(new, routed("rz", round(twoPoints, { from = 7, to = 9, days = 2 })), "route.hours.days", "unknown hours field")

local authorPoints = {
    { x = 10, y = 20, z = 0, wait = 600, emote = "wavehi" },
    { x = 22, y = 36, z = 1, say = "Mind the wire." },
    { x = 10, y = 0, z = 0, emote = "salute" },
}
local authorRoute = round(authorPoints, { from = 20, to = 6 })
check(new.folk.define(routed("walker", authorRoute, { at = { x = 10, y = 20, z = 0 } })) == true,
    "a route of three points, the farthest exactly at the radius, a night round")
for index = 1, 16 do many[index] = { x = 10 + index % 3, y = 20, z = 0 } end
many[17] = nil
check(new.folk.define(routed("sixteen", round(many))) == true, "sixteen points")
check(new.folk.define(routed("badmove", round({ twoPoints[1], { x = 14, y = 20, z = 0, emote = "moonwalk" } }))) == true,
    "an emote name the game lacks passes the define-time shape check")
local routeEntry = SC.FolkDefinition.copy(routed("routecopy", authorRoute), "t.route",
    function(value) return value end, { api14 = true })
authorPoints[1].x, authorRoute.hours.from = 11, 3
check(routeEntry and routeEntry.moves == "route" and routeEntry.route.points[1].x == 10
    and routeEntry.route.points[1].wait == 600 and routeEntry.route.points[1].emote == "wavehi"
    and routeEntry.route.points[2].wait == 0 and routeEntry.route.points[2].say == "Mind the wire."
    and routeEntry.route.points[3].emote == "salute" and routeEntry.route.hours.from == 20
    and routeEntry.route.hours.to == 6 and routeEntry.route.points ~= authorPoints,
    "the route is copied away from the author's tables, a missing wait is 0")

-- Accepted shapes, copied away from the author's tables.
local home = { x = 10, y = 20, z = 0 }
local where = { at = home }
local plain = placed("plain", nil, where)
check(new.folk.define(plain) == true, "a placed Folk defines with the default radius")
home.x, where.radius, plain.protect = 99, 3, "room"
check(new.folk.define(placed("full", { moves = "pace", protect = "room", clear = 30 },
    { at = { x = -5, y = 1000000, z = -32 }, radius = 30 })) == true, "pace, room protection, clear 30, radius 30")
check(new.folk.define(placed("edges", { protect = "building", clear = 1 },
    { at = { x = 0, y = 0, z = 31 }, radius = 1 })) == true, "building protection, clear 1, radius 1")
check(new.folk.define(placed("offmap", nil, { at = { x = 60000, y = 20, z = 0 } })) == true,
    "a square past the map passes the define-time check")
check(old.folk.define(placed("rooms", nil, { rooms = { "garage" } })) == true, "a 1.3 Folk with rooms still defines")
check(new.folk.define(placed("roomsnew", nil, { rooms = { "garage" } })) == true, "a 1.4 Folk with rooms still defines")

-- The stored definition keeps its own copy of where.at too: the author's
-- table changed afterwards changes nothing.
local authorAt = { x = 7, y = 8, z = 0 }
local entry = SC.FolkDefinition.copy(placed("copied", nil, { at = authorAt, radius = 4 }), "t.placed",
    function(value) return value end, { api14 = true })
authorAt.x = 70
check(entry and entry.where.at ~= authorAt and entry.where.at.x == 7 and entry.placed.x == 7
    and entry.where.radius == 4, "the definition copies where.at away from the author's table")

-- Bind through the real binder: the template carries the home, the move
-- style gets the home square as its post, and the map check runs.
local templates, styles = {}, {}
SC.FolkMoves = { style = function(name, options)
    styles[#styles + 1] = { name = name, options = options }
    return { intentFor = function() end, update = function() end }
end }
SC.Oddballs = { add = function(template)
    templates[template.id] = template
    return true
end }
local validCalls = 0
function getWorld()
    return { getMetaGrid = function()
        return { isValidSquare = function(_, x, y)
            validCalls = validCalls + 1
            return x < 50000 and y <= 1000000
        end }
    end }
end
SC.Relationship = { isEmote = function(name) return name == "wavehi" or name == "salute" end }
local spoken = {}
SC.Oddballs.say = function(actor, line, options)
    spoken[#spoken + 1] = { actor = actor, line = line, id = options.id, beat = options.beat }
    return true
end
Host.bindFolk(SC.AddonFolk.binder(function() return true end, Host.isPublic13, nil))
check(Host.seal(), "the add-ons seal")

-- Route: the game's emote names are checked when the Folk binds; the style
-- gets the copied round and a speaker for the stops' lines.
check(templates["new.home:badmove"] == nil, "an unknown emote name does not bind")
check(table.concat(logs, "\n"):find("new.home:badmove: route.points[2].emote must be one of the game's emote names", 1, true),
    "the refusal names the stop's emote: " .. table.concat(logs, "\n"))
local walkerStyle
for _, style in ipairs(styles) do
    if style.name == "route" and style.options and style.options.folk == "new.home:walker" then walkerStyle = style end
end
check(walkerStyle and walkerStyle.options.route.points[3].emote == "salute"
    and walkerStyle.options.route.hours.to == 6 and walkerStyle.options.post().x == 10,
    "the route style gets the round, the hours and the home post")
local talker = {}
check(walkerStyle.options.say(talker, 2, "Mind the wire.") == true and spoken[1].actor == talker
    and spoken[1].line == "Mind the wire." and spoken[1].id == "new.home:walker" and spoken[1].beat == "route2",
    "a stop's line is spoken as the Folk's own line, beat route2")

local plainTemplate = templates["new.home:plain"]
check(plainTemplate and plainTemplate.placed and plainTemplate.placed.x == 10 and plainTemplate.placed.y == 20
    and plainTemplate.placed.z == 0 and plainTemplate.placed.radius == 20 and plainTemplate.placed.protect == nil
    and plainTemplate.placed.clear == nil, "the template keeps the home as defined, radius 20")
check(plainTemplate.kind == "resident" and plainTemplate.archetype == "oddball_resident"
    and plainTemplate.rooms == nil and plainTemplate.roomContains == nil and not plainTemplate.outdoorSite,
    "a placed Folk is a resident without rooms")
local fullTemplate = templates["new.home:full"]
check(fullTemplate and fullTemplate.placed.x == -5 and fullTemplate.placed.y == 1000000
    and fullTemplate.placed.z == -32 and fullTemplate.placed.radius == 30
    and fullTemplate.placed.protect == "room" and fullTemplate.placed.clear == 30, "protect and clear reach the template")
check(templates["new.home:edges"].placed.protect == "building" and templates["new.home:edges"].placed.clear == 1,
    "building and clear 1 reach the template")
check(templates["old.home:rooms"].placed == nil and templates["new.home:roomsnew"].placed == nil,
    "Folk with rooms have no home")

-- Off the map: refused when the Folk binds, with its path.
check(templates["new.home:offmap"] == nil and validCalls >= 4, "a home outside the map does not bind")
local console = table.concat(logs, "\n")
check(console:find("new.home:offmap: where.at must be inside the map", 1, true),
    "the refusal names where.at: " .. console)
local support = {}
Host.appendSupportSummary(support)
local report = table.concat(support, "\n")
check(report:find("new.home:offmap (folk_definition_invalid at where.at)", 1, true),
    "the support summary lists the refused Folk and its field: " .. report)

-- The movement style: a placed Folk's post is its home square, and pace
-- may walk outdoors; other Folk keep the old call.
local placedStyles, roomStyles = 0, 0
for _, style in ipairs(styles) do
    if style.options then
        placedStyles = placedStyles + 1
        local post = style.options.post()
        check(style.options.anyArea == true and post.x and post.radius == nil,
            "a placed style gets a home post and anyArea")
    else
        roomStyles = roomStyles + 1
    end
end
check(placedStyles == 5 and roomStyles == 2, "five placed Folk (two with a route) got home posts, two room Folk did not")
local fullStyle
for _, style in ipairs(styles) do
    if style.name == "pace" then fullStyle = style end
end
local post = fullStyle.options.post()
check(post.x == -5 and post.y == 1000000 and post.z == -32, "the pace post is the home square")

SC_TEST_REPORT = "API_PLACED_FOLK_DEFINITION_PASS checks=" .. passed
