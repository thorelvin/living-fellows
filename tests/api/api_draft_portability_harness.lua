-- SPDX-License-Identifier: MIT
-- The same assertions also run with a fresh file-load definition built by
-- an independent export fixture, in a separate Kahlua world.
local SC = LivingFellows
local API, Host = SC.API, SC.ApiHost
local owner, name = "draft.export", "price"
local standalone = SC_TEST_EXPORTED_PRICE
assert((standalone ~= nil) == (SC_TEST_GROUP == "api-draft-export"),
    "the export must load its own definition before the comparison")
local lf = standalone
if not lf then
    lf = assert(API.addon { id = owner, name = "Price household", version = "1", api = "1.0" })
    local draft = { name = name, kind = "household", members = {},
        where = { at = { x = 12093, y = 6729, z = 0 } } }
    for index, first in ipairs({ "June", "Cal" }) do
        draft.members[index] = { identity = { forename = first, surname = "Price",
            gender = index == 1 and "female" or "male" } }
    end
    assert(lf.definitions.validate("groups", draft))
    assert(lf.groups.define(draft))
    assert(not draft.where.radius and draft.where.at.x == 12093 and #draft.members == 2
        and draft.members[1].identity.forename == "June" and draft.members[2].identity.forename == "Cal")
    draft.members[1].identity.forename = "Changed"
    draft.members[1], draft.members[2] = draft.members[2], draft.members[1]
    draft.where.at.x, draft.where.radius = 15000, 7
end
assert(lf.definitions.get("groups", name).state == "queued")
Host.bindGroups(SC.AddonGroups.binder(SC.ApiPeople13.spawnRule))
assert(Host.seal())
assert(lf.definitions.get("groups", name).state == "ready")
local template = assert(SC.AddonGroups.template(owner .. ":" .. name))
local home, people = template.placed, template.setups
assert(#people == 2 and people[1].identity.forename == "June" and people[2].identity.forename == "Cal")
assert(people[1].identity.surname == "Price" and people[2].identity.surname == "Price")
assert(people[1].identity.gender == "female" and people[2].identity.gender == "male")
assert(home.x == 12093 and home.y == 6729 and home.z == 0 and home.radius == 20)
assert(home.radius == lf.definitions.limits("groups").defaultRadius.household)
SC.State.active = true
local group = assert(lf.groups.get(name))
assert(group.group == "draft.export:price" and group.state == "waiting" and #group.members == 2)
assert(group.home.x == home.x and group.home.y == home.y and group.home.z == home.z)
assert(group.setups == nil and group.home.radius == nil and group.members[1].identity == nil)
SC_TEST_REPORT = "API_PORTABLE_PASS source=" .. (standalone and "export" or "draft")
    .. " names=" .. people[1].identity.forename .. "," .. people[2].identity.forename
    .. " home=" .. home.x .. "," .. home.y .. "," .. home.z .. " radius=" .. home.radius
