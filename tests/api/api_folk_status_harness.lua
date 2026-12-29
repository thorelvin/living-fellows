-- SPDX-License-Identifier: MIT
-- API 1.0 lf.folk.get (0.27.464): every FolkStatus state built from a saved
-- Folk record (SCAddonFolk.status), the copy, damaged saved values, and the
-- facade's gates (SCApiFolk). The real record reads run in the add-on kit
-- round trip (folk_status_checks.lua).
local SC = LivingFellows
local API, Host = SC.API, SC.ApiHost

print = function() end
local passed = 0
local function check(value, message)
    assert(value, message)
    passed = passed + 1
end

-- Saved records by qualified ID, as SCOddballs.folkRecord reads them.
local saved, asked, homes = {}, {}, {}
SC.Oddballs = { folkRecord = function(id)
    asked[#asked + 1] = id
    return saved[id]
end, placedHome = function(id) return homes[id] end }

local function group(fields)
    local value = { id = "faction-1", lifecycle = "settled", discovered = false,
        oddball = { id = "x", stage = "unmet" }, members = { { key = "member-1", actorId = "sc-p1" } } }
    for key, entry in pairs(fields or {}) do value[key] = entry end
    return value
end

local function status(record)
    saved["t.folk:case"] = record
    return SC.AddonFolk.status("t.folk:case")
end

local function same(result, expected, label)
    for key, value in pairs(expected) do
        check(result[key] == value, label .. ": " .. key .. " = " .. tostring(result[key]) .. ", expected "
            .. tostring(value))
    end
    for key in pairs(result) do
        check(expected[key] ~= nil, label .. ": unexpected field " .. key)
    end
end

-- waiting: no saved appearance yet.
same(status({ appeared = false }), { folk = "t.folk:case", stage = "unmet", met = false, state = "waiting" },
    "waiting")

-- active: in the world or asleep in its home, met or not, on trial or not.
same(status({ appeared = true, group = group() }),
    { folk = "t.folk:case", stage = "unmet", met = false, state = "active", person = "sc-p1" }, "active")
local met = group({ discovered = true })
met.oddball.stage = "asked_for_water"
same(status({ appeared = true, group = met }),
    { folk = "t.folk:case", stage = "asked_for_water", met = true, state = "active", person = "sc-p1" },
    "active and met")
local trial = group({ discovered = true, recruitment = { status = "trial", actorId = "sc-p1" } })
trial.members[1].away = "recruitment_trial"
same(status({ appeared = true, group = trial }),
    { folk = "t.folk:case", stage = "unmet", met = true, state = "active", person = "sc-p1" }, "trial")
local asleep = group()
asleep.members[1].hibernated, asleep.members[1].snapshot = true, { id = "sc-p1" }
same(status({ appeared = true, group = asleep }),
    { folk = "t.folk:case", stage = "unmet", met = false, state = "active", person = "sc-p1" }, "hibernated")
local returned = group({ discovered = true, recruitment = { status = "returned", actorId = "sc-p1" } })
same(status({ appeared = true, group = returned }),
    { folk = "t.folk:case", stage = "unmet", met = true, state = "active", person = "sc-p1" }, "trial ended")

-- recruited, then dead or left; the companion ID stays.
local function joined(fields)
    local value = group({ lifecycle = "destroyed", discovered = true,
        recruitment = { status = "joined", joinedActorId = "sc-p1", actorId = "sc-p1" } })
    value.members[1] = { key = "member-1", departed = true, departedActorId = "sc-p1" }
    for key, entry in pairs(fields or {}) do value[key] = entry end
    return value
end
same(status({ appeared = true, ended = "recruited", group = joined() }),
    { folk = "t.folk:case", stage = "unmet", met = true, state = "recruited", companion = "sc-p1" }, "recruited")
same(status({ appeared = true, group = joined() }),
    { folk = "t.folk:case", stage = "unmet", met = true, state = "recruited", companion = "sc-p1" },
    "joined without an ending record")
same(status({ appeared = true, ended = "left", group = joined() }),
    { folk = "t.folk:case", stage = "unmet", met = true, state = "left", companion = "sc-p1" }, "left after joining")
same(status({ appeared = true, ended = "dead", group = joined() }),
    { folk = "t.folk:case", stage = "unmet", met = true, state = "dead", companion = "sc-p1" }, "dead after joining")
local diedMissing = joined()
diedMissing.members[1].alive = false
same(status({ appeared = true, ended = "recruited", group = diedMissing }),
    { folk = "t.folk:case", stage = "unmet", met = true, state = "dead", companion = "sc-p1" },
    "a joined companion's death is read from the member while the ending still says recruited")
local diedRecruitment = joined({ recruitment = { status = "dead", joinedActorId = "sc-p1" } })
same(status({ appeared = true, ended = "recruited", group = diedRecruitment }),
    { folk = "t.folk:case", stage = "unmet", met = true, state = "dead", companion = "sc-p1" },
    "a dead recruitment wins over recruited")

-- dead, left and retired before joining.
local killed = group({ lifecycle = "destroyed", discovered = true })
killed.members[1] = { key = "member-1", alive = false }
killed.oddball.stage = "owed_a_favour"
same(status({ appeared = true, ended = "dead", group = killed }),
    { folk = "t.folk:case", stage = "owed_a_favour", met = true, state = "dead" }, "dead before joining")
local walked = group({ lifecycle = "destroyed" })
walked.members[1] = { key = "member-1", departed = true, departedActorId = "sc-p1" }
same(status({ appeared = true, ended = "addon_missing", group = walked }),
    { folk = "t.folk:case", stage = "unmet", met = false, state = "left" }, "walked off when the add-on was missing")
same(status({ appeared = true, ended = "resolved", group = group({ lifecycle = "destroyed" }) }),
    { folk = "t.folk:case", stage = "unmet", met = false, state = "retired" }, "another ending")
same(status({ appeared = true }), { folk = "t.folk:case", stage = "unmet", met = false, state = "retired" },
    "appeared, but the group is gone")
same(status({ appeared = true, group = group({ lifecycle = "destroyed" }) }),
    { folk = "t.folk:case", stage = "unmet", met = false, state = "retired" }, "destroyed without an ending")
same(status({ appeared = false, ended = "addon_missing" }),
    { folk = "t.folk:case", stage = "unmet", met = false, state = "left" }, "an ending without an appearance")

-- Damaged saved values read safely.
local odd = group({ recruitment = { status = "joined", joinedActorId = 5 }, members = "broken" })
odd.oddball.stage = 12
same(status({ appeared = true, ended = 7, group = odd }),
    { folk = "t.folk:case", stage = "unmet", met = false, state = "recruited" },
    "a number stage, a number companion and a broken member list")
same(status({ appeared = true, ended = { "x" }, group = group({ members = { "broken" } }) }),
    { folk = "t.folk:case", stage = "unmet", met = false, state = "retired" }, "a table ending")
local blank = group()
blank.members[1].actorId = ""
same(status({ appeared = true, group = blank }),
    { folk = "t.folk:case", stage = "unmet", met = false, state = "active" }, "an empty person ID")

-- A placed Folk (0.27.467) reads its home square in every state, as a copy;
-- the radius and options stay private.
homes["t.folk:case"] = { x = 10, y = 20, z = 1, radius = 12, protect = "room", clear = 5 }
local placed = status({ appeared = false })
check(placed.state == "waiting" and placed.home and placed.home.x == 10 and placed.home.y == 20
    and placed.home.z == 1 and placed.home.radius == nil and placed.home.protect == nil,
    "a placed Folk reads home { x, y, z }")
placed.home.x = 99
check(status({ appeared = true, group = group() }).home.x == 10, "the home is a fresh copy")
local active = status({ appeared = true, group = group() })
check(active.state == "active" and active.person == "sc-p1" and active.home.z == 1, "an active placed Folk keeps home")
homes["t.folk:case"] = nil

-- A fresh copy every call; changing it changes nothing.
local live = group({ discovered = true })
saved["t.folk:copy"] = { appeared = true, group = live }
local first, second = SC.AddonFolk.status("t.folk:copy"), SC.AddonFolk.status("t.folk:copy")
check(first ~= second, "each call returns a new table")
first.state, first.met, first.person, first.stage = "recruited", false, "sc-other", "edited"
check(live.discovered == true and live.oddball.stage == "unmet" and live.members[1].actorId == "sc-p1",
    "editing the copy leaves the saved record alone")
local third = SC.AddonFolk.status("t.folk:copy")
check(third.state == "active" and third.met == true and third.person == "sc-p1" and third.stage == "unmet",
    "a later read is unchanged")
check(SC.AddonFolk.status("t.folk:none") == nil, "no record, no status")

-- The facade: the add-on's own Folk by local name.
local one = assert(API.addon({ id = "t.folk", name = "One", version = "1", api = "1.0" }))
local two = assert(API.addon({ id = "u.folk", name = "Two", version = "1", api = "1.0" }))
check(type(one.folk.get) == "function", "the handle exposes folk.get")
local function refused(addon, name, why)
    local ok, detail = addon.folk.setStage(name, "changed")
    check(ok == false and detail == why, "setStage refuses " .. why)
    ok, detail = addon.folk.leave(name)
    check(ok == false and detail == why, "leave refuses " .. why)
end
refused(one, "case", "api_unavailable")
local value, reason = one.folk.get("case")
check(value == nil and reason == "api_unavailable", "before the add-ons seal: api_unavailable")
SC.State = SC.State or {}
SC.State.active = false
check(Host.seal(), "the add-ons seal")
refused(one, "case", "api_unavailable")
value, reason = one.folk.get("case")
check(value == nil and reason == "api_unavailable", "before the world is running: api_unavailable")
SC.State.active = true

saved["t.folk:case"] = { appeared = true, group = met }
asked = {}
value = one.folk.get("case")
check(value and value.folk == "t.folk:case" and value.state == "active" and value.met == true
    and value.stage == "asked_for_water" and asked[1] == "t.folk:case", "get reads its own Folk by local name")
value, reason = two.folk.get("case")
check(value == nil and reason == "folk_not_found" and asked[2] == "u.folk:case",
    "another add-on's local name is its own, and it has no such Folk")
asked = {}
for _, name in ipairs({ "t.folk:case", "sleeping_it_off", "Upper", "", string.rep("a", 48), 5, false }) do
    value, reason = one.folk.get(name)
    check(value == nil and reason == "folk_not_found", "unreadable name " .. tostring(name))
end
check(asked[1] == "t.folk:sleeping_it_off" and #asked == 1,
    "a built-in Folk's ID is only ever looked up under the add-on's own prefix")
value, reason = one.folk.get()
check(value == nil and reason == "folk_not_found", "no name")
refused(one, nil, "folk_not_found")
refused(one, "t.folk:case", "folk_not_found")
refused(one, "sleeping_it_off", "folk_not_found")
refused(two, "case", "folk_not_found")

local recordOne
for _, record in ipairs(Host.ordered()) do
    if record.id == "t.folk" then recordOne = record end
end
Host.disable(recordOne, "folk", "test")
refused(one, "case", "api_unavailable")
value, reason = one.folk.get("case")
check(value == nil and reason == "api_unavailable", "a disabled Folk area: api_unavailable")
local api = SC.ApiFolk
SC.ApiFolk = nil
refused(two, "case", "api_unavailable")
value, reason = two.folk.get("case")
check(value == nil and reason == "api_unavailable", "without SCApiFolk: api_unavailable")
SC.ApiFolk = api
local folk = SC.AddonFolk
SC.AddonFolk = nil
refused(two, "case", "api_unavailable")
value, reason = two.folk.get("case")
check(value == nil and reason == "api_unavailable", "without SCAddonFolk: api_unavailable")
SC.AddonFolk = folk

SC_TEST_REPORT = "API_FOLK_STATUS_PASS checks=" .. passed
