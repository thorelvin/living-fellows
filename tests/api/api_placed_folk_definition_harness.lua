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
Host.bindFolk(SC.AddonFolk.binder(function() return true end, Host.isPublic13, nil))
check(Host.seal(), "the add-ons seal")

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
check(placedStyles == 3 and roomStyles == 2, "three placed Folk got home posts, two room Folk did not")
local fullStyle
for _, style in ipairs(styles) do
    if style.name == "pace" then fullStyle = style end
end
local post = fullStyle.options.post()
check(post.x == -5 and post.y == 1000000 and post.z == -32, "the pace post is the home square")

SC_TEST_REPORT = "API_PLACED_FOLK_DEFINITION_PASS checks=" .. passed
