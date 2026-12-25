-- SPDX-License-Identifier: MIT
-- API 1.4 add-on households (0.27.469) and bandit camps (0.27.470):
-- lf.groups.define's define-time
-- checks and their paths, the 1.4 gate, the limits, the copy away from the
-- author's tables, and the seal-time member checks through the real binder
-- (SCAddonGroups with SC.PeopleSetup.validate and the spawn rules).
local SC = LivingFellows
local API, Host = SC.API, SC.ApiHost

local logs = {}
print = function(line) logs[#logs + 1] = line end
local passed = 0
local function check(value, message)
    assert(value, message)
    passed = passed + 1
end

-- The game data the seal-time checks read (as the people-setup harness).
ItemType = { WEAPON = "weapon" }
Perks = { MAX = {}, None = {} }
function Perks.FromString(name)
    if name ~= "Doctor" and name ~= "Carpentry" then return Perks.MAX end
    return { getId = function() return name end }
end
local kinds = {
    ["Base.Hammer"] = { weapon = true },
    ["Base.Plank"] = {},
    ["Base.Nails"] = {},
    ["Base.Pistol"] = { weapon = true, ranged = true, ammo = "Base.Bullets9mm" },
    ["Base.Shotgun"] = { weapon = true, ranged = true, ammo = "Base.ShotgunShells" },
    ["Base.Bandage"] = {},
    ["Base.Tshirt_DefaultTEXTURE"] = { clothes = true },
}
function getScriptManager()
    return { FindItem = function(_, name)
        local kind = kinds[name]
        if not kind then return nil end
        return {
            getFullName = function() return name end,
            getBodyLocation = function() return kind.clothes and "Torso" or nil end,
            getClothingItem = function() return nil end,
            isItemType = function(_, category) return kind.weapon == true and category == ItemType.WEAPON end,
            isRanged = function() return kind.ranged == true end,
            getAmmoType = function() return kind.ammo and { getItemKey = function() return kind.ammo end } end,
        }
    end }
end
SC.Background = { normalizeProfession = function(value)
    return (value == "nurse" or value == "carpenter") and value or nil
end }

check(Host.preview("1.4"), "the 1.4 preview opens before the first add-on")
local old = assert(API.addon { id = "old.camp", name = "Old", version = "1", api = "1.3" })
local new = assert(API.addon { id = "new.camp", name = "New", version = "1", api = "1.4" })
check(old.groups == nil, "a 1.3 add-on has no lf.groups")
check(type(new.groups) == "table" and type(new.groups.define) == "function" and type(new.groups.get) == "function",
    "a 1.4 add-on has lf.groups.define and lf.groups.get")

local function person(fields)
    local member = { identity = { gender = "female" } }
    for key, value in pairs(fields or {}) do member[key] = value end
    return member
end

local function household(name, fields)
    local definition = { name = name, kind = "household", members = { person() } }
    for key, value in pairs(fields or {}) do definition[key] = value end
    return definition
end

local function refuse(definition, path, label, handle)
    local okay, reason, field = (handle or new).groups.define(definition)
    check(okay == false and reason == "group_definition_invalid" and field == path,
        (label or path) .. ": expected group_definition_invalid at " .. tostring(path) .. ", got "
            .. tostring(okay) .. " " .. tostring(reason) .. " at " .. tostring(field))
end

-- The definition itself.
refuse(5, "definition", "a number")
refuse(setmetatable(household("m0"), {}), "definition", "a table with a metatable")
refuse(household("u0", { size = 3 }), "size", "an unknown field")
check(logs[#logs] and logs[#logs]:find("new.camp: size is not a supported field", 1, true),
    "and the log names the field and the rule: " .. tostring(logs[#logs]))
refuse(household("bad name"), "name", "a name with a space")
local nameless = household("x")
nameless.name = nil
refuse(nameless, "name", "no name")
refuse(household("k0", { kind = "Bandits" }), "kind", "bandits is exact too")
check(logs[#logs]:find("kind must be household or bandits", 1, true), "and the log names both kinds: " .. logs[#logs])
local kindless = household("k1")
kindless.kind = nil
refuse(kindless, "kind", "no kind")
refuse(household("k2", { kind = "Household" }), "kind", "kind is exact")
refuse(household("l0", { label = "" }), "label", "a blank label")
refuse(household("l1", { label = string.rep("a", 49) }), "label", "a 49-byte label")
refuse(household("l2", { label = 5 }), "label", "a number label")

-- Members: one to four people.
refuse(household("p0", { members = false }), "members", "members false")
refuse(household("p1", { members = {} }), "members", "no members")
refuse(household("p2", { members = { person(), person(), person(), person(), person() } }), "members", "five members")
refuse(household("p3", { members = { person(), nil, person() } }), "members", "a gap in the list")
refuse(household("p4", { members = { 5 } }), "members[1]", "a number member")
refuse(household("p5", { members = { person({ health = 50 }) } }), "members[1].health", "health is not a member field")
refuse(household("p6", { members = { person(), person({ needs = {} }) } }), "members[2].needs", "needs neither")

-- Identity: a gender, both names or neither.
refuse(household("i0", { members = { { appearance = { outfit = "Tourist" } } } }), "members[1].identity", "no identity")
refuse(household("i1", { members = { person({ identity = { gender = "other" } }) } }),
    "members[1].identity.gender", "an unknown gender")
refuse(household("i2", { members = { person({ identity = { gender = "male", forename = "Roy" } }) } }),
    "members[1].identity.surname", "a forename alone")
check(logs[#logs]:find("members[1].identity.surname must be given with the other name, or both left out", 1, true),
    "and the log says both names or neither: " .. logs[#logs])
refuse(household("i3", { members = { person({ identity = { gender = "male", surname = "Mattingly" } }) } }),
    "members[1].identity.forename", "a surname alone")
refuse(household("i4", { members = { person({ identity = { gender = "male", forename = "", surname = "X" } }) } }),
    "members[1].identity.forename", "a blank forename")
refuse(household("i5", { members = { person({ identity = { gender = "male", personality = "grumpy" } }) } }),
    "members[1].identity.personality", "an unknown personality")
refuse(household("i6", { members = { person({ identity = { gender = "male", background = 5 } }) } }),
    "members[1].identity.background", "a number background")
refuse(household("i7", { members = { person({ identity = { gender = "male", nickname = "Doc" } }) } }),
    "members[1].identity.nickname", "an unknown identity field")

-- Appearance, kit, weapon, skills and relationship: lf.people.spawn's shapes.
refuse(household("a0", { members = { person({ appearance = "Tourist" }) } }), "members[1].appearance", "text appearance")
refuse(household("a1", { members = { person({ appearance = { outfit = function() end } }) } }),
    "members[1].appearance.outfit", "a function in appearance")
refuse(household("a2", { members = { person({ appearance = { hairColor = { 0 / 0, 0, 0 } } }) } }),
    "members[1].appearance.hairColor.1", "NaN in appearance")
local kitOf21 = {}
for index = 1, 21 do kitOf21[index] = "Base.Plank" end
refuse(household("c0", { members = { person({ kit = "Base.Plank" }) } }), "members[1].kit", "text kit")
refuse(household("c1", { members = { person({ kit = kitOf21 }) } }), "members[1].kit", "21 kit items")
refuse(household("c2", { members = { person({ kit = { "Plank" } }) } }), "members[1].kit[1]", "a kit item without module")
refuse(household("w0", { members = { person({ weapon = "Base.Pistol" }) } }), "members[1].weapon", "text weapon")
refuse(household("w1", { members = { person({ weapon = { type = "Pistol" } }) } }), "members[1].weapon.type", "a weapon without module")
refuse(household("w2", { members = { person({ weapon = { type = "Base.Pistol", loaded = "yes" } }) } }),
    "members[1].weapon.loaded", "loaded as text")
refuse(household("w3", { members = { person({ weapon = { type = "Base.Pistol", ammo = 61 } }) } }),
    "members[1].weapon.ammo", "61 rounds")
refuse(household("w4", { members = { person({ weapon = { type = "Base.Pistol", scope = true } }) } }),
    "members[1].weapon.scope", "an unknown weapon field")
refuse(household("s0", { members = { person({ skills = { Doctor = 6 } }) } }), "members[1].skills.Doctor", "skill level 6")
refuse(household("s1", { members = { person({ skills = { Juggling = 1 } }) } }), "members[1].skills.Juggling", "an unknown perk")
refuse(household("s2", { members = { person({ skills = 3 }) } }), "members[1].skills", "a number for skills")
refuse(household("r0", { members = { person({ relationship = { trust = 51 } }) } }),
    "members[1].relationship.trust", "trust 51")
refuse(household("r1", { members = { person({ relationship = {} }) } }), "members[1].relationship", "an empty relationship")
refuse(household("r2", { members = { person({ relationship = { love = 1 } }) } }),
    "members[1].relationship.love", "an unknown relationship field")

-- Where: only at and radius; protect and clear need it.
refuse(household("h0", { where = { rooms = { "kitchen" } } }), "where.rooms", "rooms are not a group placement")
refuse(household("h1", { where = { radius = 5 } }), "where.at", "a radius alone")
refuse(household("h2", { where = { at = { x = 1.5, y = 2, z = 0 } } }), "where.at.x", "a fractional x")
refuse(household("h3", { where = { at = { x = 1, y = 2 } } }), "where.at.z", "no z")
refuse(household("h4", { where = { at = { x = 1, y = 2, z = 0, w = 1 } } }), "where.at.w", "an unknown at field")
refuse(household("h5", { where = { at = { x = 1, y = 2, z = 0 }, radius = 31 } }), "where.radius", "radius 31")
refuse(household("h6", { protect = "room" }), "protect", "protect without where")
refuse(household("h7", { where = { at = { x = 1, y = 2, z = 0 } }, protect = "house" }), "protect", "protect house")
refuse(household("h8", { clear = 10 }), "clear", "clear without where")
refuse(household("h9", { where = { at = { x = 1, y = 2, z = 0 } }, clear = 31 }), "clear", "clear 31")

-- Days.
refuse(household("d0", { firstDay = -1 }), "firstDay", "a negative first day")
refuse(household("d1", { lastDay = 2.5 }), "lastDay", "a fractional last day")
refuse(household("d2", { firstDay = 10, lastDay = 9 }), "lastDay", "a last day before the first")
refuse(household("d3", { lastDay = -1 }), "lastDay", "a negative last day before the first day 0")

-- Accepted: the least and the most a household can say.
check(new.groups.define(household("least")) == true, "one member with only a gender")
local authorMembers = {
    person({ identity = { gender = "male", forename = "Roy", surname = "Mattingly", personality = "brave",
        background = "carpenter" }, appearance = { outfit = "Farmer", skin = 2 },
        kit = { "Base.Hammer", "Base.Plank", "Base.Plank", "Base.Nails" }, skills = { Carpentry = 4 },
        relationship = { trust = 20 } }),
    person({ identity = { gender = "female", forename = "Beverly", surname = "Kirby" },
        weapon = { type = "Base.Pistol", loaded = true, ammo = 12 } }),
    person({ identity = { gender = "female" }, appearance = { clothes = { "Base.Tshirt_DefaultTEXTURE" } } }),
    person({ identity = { gender = "male", personality = "caring" }, kit = {} }),
}
local authorWhere = { at = { x = 100, y = 200, z = 0 }, radius = 12 }
local full = household("kirbys", { label = "The Kirby Place", members = authorMembers, where = authorWhere,
    protect = "building", clear = 8, firstDay = 2, lastDay = 40 })
check(new.groups.define(full) == true, "four members, a label, a home, protect, clear and days")
check(new.groups.define(household("kirbys")) == false, "a name is used once")
local okay, reason, field = new.groups.define(household("kirbys"))
check(okay == false and reason == "group_name_taken" and field == "name", "group_name_taken at name")
check(new.groups.define(household("translated", { label = { translate = "UI_Camp_Label" },
    members = { person({ identity = { gender = "male", forename = { translate = "UI_First" },
        surname = { translate = "UI_Last" } } }) } })) == true, "translation keys for the label and names")
check(new.groups.define(household("same", { firstDay = 5, lastDay = 5 })) == true, "a one-day window")

-- The stored copy keeps its own tables.
local entry = SC.GroupDefinition.copy(household("copy", { members = authorMembers, where = authorWhere,
    label = "Copy" }), "t.copy", function(value) return value end)
authorMembers[1].kit[1], authorMembers[1].appearance.skin, authorWhere.at.x = "Base.Bandage", 9, 1
authorMembers[1].skills.Carpentry, authorMembers[2].weapon.ammo = 1, 2
check(entry and entry.id == "t.copy:copy" and entry.owner == "t.copy" and entry.kind == "household"
    and entry.members[1].kit[1] == "Base.Hammer" and entry.members[1].appearance.skin == 2
    and entry.members[1].skills.Carpentry == 4 and entry.members[2].weapon.ammo == 12
    and entry.placed.x == 100 and entry.placed.radius == 12 and entry.label == "Copy",
    "the definition copies members and home away from the author's tables")
check(entry.members[4].kit and #entry.members[4].kit == 0, "an empty kit stays an empty kit (no LF gear)")
check(entry.members[3].identity.forename == nil and entry.members[3].identity.surname == nil,
    "a member without names keeps none")
local defaulted = SC.GroupDefinition.copy(household("radius", { where = { at = { x = 1, y = 2, z = 3 } } }),
    "t.copy", function(value) return value end)
check(defaulted.placed.radius == 20 and defaulted.placed.z == 3 and defaulted.firstDay == nil,
    "the home radius defaults to 20")
local campCopy, campWhy = SC.GroupDefinition.copy(household("camp", { kind = "bandits", where = { at = { x = 1, y = 2, z = 0 } } }),
    "t.copy", function(value) return value end)
check(campCopy ~= nil, "kind = \"bandits\" is accepted: " .. tostring(campWhy))
check(campCopy.kind == "bandits" and campCopy.placed.radius == 24, "a camp's home radius defaults to 24 (LF's camp chase)")
refuse(household("camp31", { kind = "bandits", where = { at = { x = 1, y = 2, z = 0 }, radius = 31 } }),
    "where.radius", "a camp's radius 31")

-- Bandit camps (0.27.470): the same shape with kind = "bandits".
local camps = assert(API.addon { id = "camp.one", name = "Camps", version = "1", api = "1.4" })
check(camps.groups.define(household("raiders", { kind = "bandits", label = "The Rail Gang",
    members = { person({ weapon = { type = "Base.Pistol" } }), person({ kit = { "Base.Hammer" } }), person() },
    where = { at = { x = 300, y = 300, z = 0 }, radius = 16 }, protect = "room", clear = 5, firstDay = 6,
    lastDay = 60 })) == true, "a placed camp with a label, a home, protect, clear and days")
check(camps.groups.define(household("brawlers", { kind = "bandits",
    members = { person({ kit = { "Base.Hammer" } }), person() } })) == true, "a random camp")

-- Checks only the game's data can make wait for the seal: an item it lacks,
-- a weapon that is not one, a background LF lacks.
local checked = assert(API.addon { id = "check.camp", name = "Check", version = "1", api = "1.4" })
check(checked.groups.define(household("badkit", { members = { person(), person({ kit = { "Base.Nothing" } }) } })) == true,
    "an unknown kit item passes the define-time shape check")
check(checked.groups.define(household("badweapon", { members = { person({ weapon = { type = "Base.Plank" } }) } })) == true,
    "a plank as a weapon passes the define-time shape check")
check(checked.groups.define(household("badbackground", { members = {
    person({ identity = { gender = "male", background = "astronaut" } }) } })) == true,
    "an unknown background passes the define-time shape check")

-- Four groups an add-on, sixteen in all (new.camp 4, check.camp 3).
check(new.groups.define(household("fifth")) == false, "the fifth group of an add-on is refused")
okay, reason = new.groups.define(household("sixth"))
check(okay == false and reason == "group_limit_reached", "group_limit_reached: " .. tostring(reason))
-- (camp.one 2, more1 4, more2 2.)
for index = 1, 2 do
    local more = assert(API.addon { id = "more" .. index, name = "More", version = "1", api = "1.4" })
    for count = 1, 6 - 2 * index do
        check(more.groups.define(household("g" .. count)) == true, "more" .. index .. " group " .. count)
    end
end
local more3 = assert(API.addon { id = "more3", name = "More", version = "1", api = "1.4" })
check(more3.groups.define(household("g1")) == true, "the sixteenth group in all")
okay, reason = more3.groups.define(household("g2"))
check(okay == false and reason == "group_limit_reached", "the seventeenth group in all is refused, though more3 has one")

-- Bind through the real binder, with the API's spawn rules (as the
-- bootstrap binds it). Translation keys are read at the seal.
local english = { UI_Camp_Label = "Embry Farm", UI_First = "Lowell", UI_Last = "Embry" }
SCBridge = {
    addonEnglishText = function(key) return english[key] end,
    addonLocaleText = function(key) return english[key] end,
    addonTextLanguage = function() return "EN" end,
}
Host.bindGroups(SC.AddonGroups.binder(SC.ApiPeople13.spawnRule))
check(Host.seal(), "the add-ons seal")

local console = table.concat(logs, "\n")
local function bound(id) return SC.AddonGroups.template(id) ~= nil end
check(bound("new.camp:least") and bound("new.camp:kirbys") and bound("new.camp:translated") and bound("new.camp:same"),
    "the accepted households bind")
local kirbys = SC.AddonGroups.template("new.camp:kirbys")
check(#kirbys.setups == 4 and kirbys.label == "The Kirby Place" and kirbys.owner == "new.camp"
    and kirbys.placed.x == 100 and kirbys.placed.protect == "building" and kirbys.placed.clear == 8
    and kirbys.firstDay == 2 and kirbys.lastDay == 40, "the template keeps the definition")
local roy = kirbys.setups[1]
check(roy.identity.forename == "Roy" and roy.identity.background == "carpenter" and roy.identity.personality == "brave"
    and roy.appearance.outfit == "Farmer" and #roy.kit == 4 and roy.skills[1].id == "Carpentry"
    and roy.skills[1].level == 4 and roy.relationship.trust == 20,
    "a member's setup is lf.people.spawn's checked setup")
check(kirbys.setups[2].weapon.type == "Base.Pistol" and kirbys.setups[2].weapon.loaded == true
    and kirbys.setups[2].kit == nil, "a weapon without a kit")
check(kirbys.setups[3].appearance.clothes[1].type == "Base.Tshirt_DefaultTEXTURE", "worn clothes")
check(kirbys.setups[4].kit and #kirbys.setups[4].kit == 0 and kirbys.setups[4].weapon == nil,
    "an empty kit reaches the setup")
check(console:find("new.camp 1: ", 1, true) and console:find("4/4 groups bound", 1, true),
    "the seal summary counts the bound groups: " .. console)
check(kirbys.kind == "household" and kirbys.archetype == "barricaded_household" and kirbys.arms == nil,
    "a household template: LF's household, no camp arms")

-- A camp's arms come from its people's gear (user, 2026-12-25).
local raiders = SC.AddonGroups.template("camp.one:raiders")
check(raiders and raiders.kind == "bandits" and raiders.archetype == "bandit_camp" and raiders.placed.radius == 16
    and raiders.placed.protect == "room" and raiders.label == "The Rail Gang",
    "a camp template: LF's bandit camp, its home and label")
check(raiders.arms.tier == "armed" and raiders.arms.firearmKind == "pistol",
    "a pistol in one member's hand arms the camp (pistol ammunition)")
local brawlers = SC.AddonGroups.template("camp.one:brawlers")
check(brawlers.arms.tier == "melee" and brawlers.arms.firearmKind == nil, "gear with no firearm: a melee camp")
local shotgun = SC.AddonGroups.arms({ { kit = { "Base.Hammer", "Base.Shotgun" } }, {} })
check(shotgun.tier == "armed" and shotgun.firearmKind == "shotgun", "a shotgun in a kit: shells")
check(SC.AddonGroups.arms({ {}, {} }) == nil and SC.AddonGroups.arms({ { kit = {} } }).tier == "melee",
    "nobody brings gear: LF's day rule; an empty kit is gear (melee)")
check(console:find("camp.one 1: ", 1, true) and console:find("2/2 groups bound", 1, true),
    "the camps bind: " .. console)
local translated = SC.AddonGroups.template("new.camp:translated")
check(translated.label.translate == "UI_Camp_Label" and translated.setups[1].identity.forename.translate == "UI_First",
    "translated names stay keys for the player's language")

-- The seal-time refusals: nothing binds, the log and the support summary
-- name the field and the spawn rule.
check(not bound("check.camp:badkit") and not bound("check.camp:badweapon") and not bound("check.camp:badbackground"),
    "a group with a member the game data refuses does not bind")
check(console:find("check.camp:badkit: members[2].kit[1] must contain up to 20 exact item types in a dense list", 1, true),
    "the kit refusal names the member and the rule: " .. console)
check(console:find("check.camp:badweapon: members[1].weapon.type must be an exact weapon item type", 1, true),
    "the weapon refusal names the field")
check(console:find("check.camp:badbackground: members[1].identity.background must be a Living Fellows background ID", 1, true),
    "the background refusal names the field")
check(console:find("0/3 groups bound, refused: check.camp:badkit (group_definition_invalid at members[2].kit[1])", 1, true),
    "the seal summary lists the refusals")
local support = {}
Host.appendSupportSummary(support)
local report = table.concat(support, "\n")
check(report:find("API groups new.camp: 4 bound of 4", 1, true), "the support summary counts them: " .. report)
check(report:find("API group refused: check.camp:badweapon (group_definition_invalid at members[1].weapon.type)", 1, true),
    "and lists each refused group")

-- lf.groups.get reads the add-on's own groups by local name only (once the
-- game runs).
check(select(2, new.groups.get("kirbys")) == "api_unavailable", "nothing is read before the game runs")
SC.State = { active = true }
local read, readReason = new.groups.get("kirbys")
check(read and read.group == "new.camp:kirbys" and read.state == "waiting" and #read.members == 4
    and read.members[1].state == "waiting" and read.home.x == 100,
    "an add-on reads its own group by local name: " .. tostring(read and read.state or readReason))
check(select(2, checked.groups.get("kirbys")) == "group_not_found",
    "another add-on never reads it by the same local name")
check(select(2, new.groups.get("new.camp:kirbys")) == "group_not_found",
    "nor by the qualified ID")
check(select(2, new.groups.get("nobody")) == "group_not_found", "an unknown name")
local campRead = camps.groups.get("raiders")
check(campRead and campRead.group == "camp.one:raiders" and campRead.kind == "bandits" and campRead.standing == "hostile"
    and campRead.state == "waiting" and #campRead.members == 3 and campRead.home.x == 300,
    "a waiting camp reads bandits, hostile, its home")
check(read.kind == "household" and read.standing == "wary", "a household reads household, wary")

SC_TEST_REPORT = "API_GROUP_DEFINITION_PASS checks=" .. passed
