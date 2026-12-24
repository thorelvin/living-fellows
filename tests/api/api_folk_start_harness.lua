-- SPDX-License-Identifier: MIT
-- API 1.4 Folk identity.background, skills and starting relationship
-- (0.27.464): the define-time checks, the 1.4 gate, the copy, and the
-- background check when the Folk binds (SCAddonFolk, real SCBackground).
local SC = LivingFellows
local API, Host = SC.API, SC.ApiHost

local logs = {}
print = function(line) logs[#logs + 1] = line end
local passed = 0
local function check(value, message)
    assert(value, message)
    passed = passed + 1
end

-- Native perk lookup as Perks.FromString answers it in 42.23: an exact map
-- of perk IDs, so Carpentry's ID is Woodwork, and anything else gives MAX.
local known = { Woodwork = true, Doctor = true, Aiming = true }
for index = 1, 70 do known["Perk" .. index] = true end
Perks = { MAX = {}, None = {} }
function Perks.FromString(name)
    if not known[name] then return Perks.MAX end
    return { getId = function() return name end }
end

check(Host.preview("1.4"), "the 1.4 preview opens before the first add-on")
local old = assert(API.addon { id = "old.folk", name = "Old", version = "1", api = "1.3" })
local new = assert(API.addon { id = "new.folk", name = "New", version = "1", api = "1.4" })

local function simple(name, fields, identity)
    local definition = {
        name = name,
        identity = { forename = "Rowan", surname = "Vale", gender = "female" },
        appearance = { outfit = "Tourist" },
        where = { rooms = { "garage" } },
        moves = "post",
    }
    for key, value in pairs(fields or {}) do definition[key] = value end
    for key, value in pairs(identity or {}) do definition.identity[key] = value end
    return definition
end

local function refuse(handle, definition, path, label)
    local okay, reason, field = handle.folk.define(definition)
    check(okay == false and reason == "folk_definition_invalid" and field == path,
        (label or path) .. ": expected folk_definition_invalid at " .. tostring(path) .. ", got "
            .. tostring(okay) .. " " .. tostring(reason) .. " at " .. tostring(field))
end

-- The three fields are API 1.4.
refuse(old, simple("a", { skills = { Woodwork = 2 } }), "skills", "1.3 skills")
refuse(old, simple("b", { relationship = { trust = 5 } }), "relationship", "1.3 relationship")
refuse(old, simple("c", nil, { background = "carpenter" }), "identity.background", "1.3 background")
check(old.folk.get == nil and type(new.folk.get) == "function", "folk.get is on 1.4 handles only")
check(old.folk.define(simple("plain")) == true, "a 1.3 Folk without them still defines")

-- identity.background: printable text up to 64 bytes now, the ID when it binds.
refuse(new, simple("d", nil, { background = "" }), "identity.background", "blank background")
refuse(new, simple("e", nil, { background = string.rep("x", 65) }), "identity.background", "long background")
refuse(new, simple("f", nil, { background = 7 }), "identity.background", "number background")
refuse(new, simple("f2", nil, { background = "car" .. string.char(9) .. "penter" }), "identity.background",
    "control character in background")

-- skills: exact native perk IDs, whole levels 0-5, at most 64.
refuse(new, simple("g", { skills = { Woodwork = 6 } }), "skills.Woodwork", "level 6")
refuse(new, simple("h", { skills = { Woodwork = 2.5 } }), "skills.Woodwork", "fractional level")
refuse(new, simple("i", { skills = { Woodwork = -1 } }), "skills.Woodwork", "negative level")
refuse(new, simple("i2", { skills = { Woodwork = "2" } }), "skills.Woodwork", "text level")
-- The name the game shows is not the ID.
refuse(new, simple("i3", { skills = { Carpentry = 2 } }), "skills.Carpentry", "shown name")
refuse(new, simple("j", { skills = { Woodworking = 2 } }), "skills.Woodworking", "unknown perk")
refuse(new, simple("k", { skills = { 2 } }), "skills", "list instead of map")
refuse(new, simple("l", { skills = 3 }), "skills", "number instead of map")
refuse(new, simple("l2", { skills = setmetatable({}, {}) }), "skills", "metatable")
local tooMany, sixtyFour = {}, {}
for index = 1, 65 do tooMany["Perk" .. index] = 1 end
for index = 1, 64 do sixtyFour["Perk" .. index] = 1 end
refuse(new, simple("m", { skills = tooMany }), "skills", "65 skills")

-- relationship: trust, bond or both, whole numbers 0-50.
refuse(new, simple("n", { relationship = { trust = 51 } }), "relationship.trust", "trust 51")
refuse(new, simple("o", { relationship = { bond = -1 } }), "relationship.bond", "bond -1")
refuse(new, simple("p", { relationship = { trust = 2.5 } }), "relationship.trust", "fractional trust")
refuse(new, simple("q", { relationship = {} }), "relationship", "empty relationship")
refuse(new, simple("r", { relationship = { trust = 5, morale = 5 } }), "relationship.morale", "unknown field")
refuse(new, simple("s", { relationship = 20 }), "relationship", "number relationship")

-- Accepted shapes, copied away from the author's tables.
local skills, relationship = { Woodwork = 3, Doctor = 0 }, { trust = 30, bond = 12 }
local full = simple("full", { skills = skills, relationship = relationship }, { background = "Carpenter" })
check(new.folk.define(full) == true, "a full 1.4 Folk defines")
skills.Woodwork, skills.Aiming, relationship.trust, full.identity.background = 5, 1, 50, "doctor"
check(new.folk.define(simple("max", { skills = sixtyFour, relationship = { bond = 50 } },
    { background = "base:doctor" })) == true, "64 skills, bond alone and a base: ID are accepted")
check(new.folk.define(simple("trust0", { skills = {}, relationship = { trust = 0 } })) == true,
    "no skills and trust 0 are accepted")
check(new.folk.define(simple("badbg", nil, { background = "astronaut" })) == true,
    "an unknown background ID passes the define-time shape check")
check(new.folk.define(simple("plainnew")) == true, "a 1.4 Folk without the new fields defines")

-- Bind through the real SCAddonFolk binder and Living Fellows' backgrounds.
local templates = {}
SC.FolkMoves = { style = function()
    return { siteFor = function() end, intentFor = function() end, update = function() end }
end }
SC.Oddballs = { add = function(template)
    templates[template.id] = template
    return true
end }
Host.bindFolk(SC.AddonFolk.binder(function() return true end, Host.isPublic13, nil))
check(Host.seal(), "the add-ons seal")

local start = SC.AddonFolk.startingProfile("new.folk:full")
check(start and start.background == "carpenter", "the background is normalized to Living Fellows' ID")
check(start.skills and #start.skills == 2 and start.skills[1].id == "Doctor" and start.skills[1].level == 0
    and start.skills[2].id == "Woodwork" and start.skills[2].level == 3,
    "skills are a sorted copy taken at define")
check(start.relationship and start.relationship.trust == 30 and start.relationship.bond == 12,
    "the relationship is a copy taken at define")
local fullTemplate = templates["new.folk:full"]
check(fullTemplate and fullTemplate.identity.background == nil and fullTemplate.identity.forename == "Rowan",
    "the background stays off the saved identity")
local max = SC.AddonFolk.startingProfile("new.folk:max")
check(max and max.background == "doctor" and #max.skills == 64 and max.relationship.bond == 50
    and max.relationship.trust == nil, "base:doctor normalizes and bond alone stays bond alone")
local zero = SC.AddonFolk.startingProfile("new.folk:trust0")
check(zero and zero.background == nil and #zero.skills == 0 and zero.relationship.trust == 0,
    "an empty skill map and trust 0 are kept")
check(SC.AddonFolk.startingProfile("new.folk:plainnew") == nil
    and SC.AddonFolk.startingProfile("old.folk:plain") == nil, "a Folk without the fields has no starting profile")
check(templates["new.folk:plainnew"] and templates["old.folk:plain"], "plain Folk still bind")

-- An unknown background is refused when the Folk binds, with its path.
check(templates["new.folk:badbg"] == nil and SC.AddonFolk.startingProfile("new.folk:badbg") == nil,
    "an unknown background ID does not bind")
local console = table.concat(logs, "\n")
check(console:find("new.folk:badbg: identity.background must be a Living Fellows background ID", 1, true),
    "the refusal names identity.background: " .. console)
local support = {}
Host.appendSupportSummary(support)
local report = table.concat(support, "\n")
check(report:find("new.folk:badbg (folk_definition_invalid at identity.background)", 1, true),
    "the support summary lists the refused Folk and its field: " .. report)
check(report:find("API Folk new.folk: 4 bound of 5", 1, true), "four of the five 1.4 Folk bound: " .. report)

-- Spawn shares the two checks.
local copy, path = SC.FolkDefinition.copySkills({ Doctor = 2 })
check(copy and copy[1].id == "Doctor" and copy[1].level == 2 and path == nil, "copySkills returns a copy")
copy, path = SC.FolkDefinition.copyRelationship({ trust = 51 })
check(copy == nil and path == "relationship.trust", "copyRelationship names the failing field")

SC_TEST_REPORT = "API_FOLK_START_PASS checks=" .. passed
