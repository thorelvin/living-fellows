-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local O, Saves = SC.Oddballs, SC.FolkSaves
local stock, active, retired = "window_spiffo_kevin", "fixture.folk:unavailable", "fixture.folk:left"
local seeded = { groupId = "added", day = 7, original = { "unread", true } }
local companion = { id = "companion", recruited = true, folk = active }
local document = {
    companions = { companion = companion },
    factionActors = { survivor = { factionId = "added" }, stockActor = { factionId = "stock" } },
    factions = { order = { "first", "added", "stock" }, groups = {
        first = {}, added = { oddball = { id = active } }, stock = { oddball = { id = stock } },
    } },
    oddballs = { version = 1, lastSeedDay = 7,
        seeded = { [stock] = { groupId = "stock", day = 5 }, [active] = seeded },
        retired = { [retired] = "gone_on_day_six" },
        pending = { id = active, groupId = "added" },
    },
}
Saves.pack(document)
local added = assert(document.addedFolk)
assert(added.version == 1 and added.seeded[active] == seeded
    and added.retired[retired] == "gone_on_day_six" and added.pending.id == active
    and added.lastSeedDay == 7 and added.groups.added.oddball.id == active
    and added.factionActors.survivor.factionId == "added", "named Folk were not packed together")
assert(document.oddballs.seeded[active] == nil and document.oddballs.retired[retired] == nil
    and document.oddballs.pending == nil and document.oddballs.lastSeedDay == 5,
    "stock encounter ledger inherited a named Folk row or cooldown")
assert(#document.factions.order == 2 and document.factions.order[2] == "stock"
    and document.factions.groups.added == nil and document.factionActors.survivor == nil
    and document.factionActors.stockActor.factionId == "stock",
    "stock factions inherited an add-on actor or active-cap group")
assert(document.companions.companion == companion, "save split moved a recruited companion")
assert(Saves.savedActor(document, "factionActors", "survivor") == added.factionActors.survivor,
    "a subsequent save cannot find the previous add-on actor receipt")
assert(O.restore(document.oddballs), "stock-only ledger was rejected")

local packed = document
document = Saves.restoreView(packed)
assert(packed.addedFolk == added and #packed.factions.order == 2
    and packed.oddballs.seeded[active] == nil and packed.factionActors.survivor == nil,
    "restore projection mutated the accepted durable envelope")
assert(document.addedFolk == nil and #document.factions.order == 3
    and document.factions.order[2] == "added" and document.factions.order[3] == "stock"
    and document.factionActors.survivor.factionId == "added", "restore lost a group, actor or faction order")
assert(O.restore(document.oddballs), "unavailable namespaced records quarantined stock Folk")
local absent = assert(O.export())
assert(absent.seeded[active].groupId == seeded.groupId
    and absent.seeded[active].day == seeded.day
    and absent.seeded[active].original[1] == seeded.original[1]
    and absent.seeded[active].original[2] == seeded.original[2]
    and absent.retired[retired] == "gone_on_day_six" and absent.pending == nil,
    "unavailable Folk records were changed or retained a pending spawn claim")

document.oddballs = absent
Saves.pack(document)
assert(document.addedFolk and document.addedFolk.pending == nil, "orphan pending survived recapture")
Saves.unpack(document)
assert(O.add({ id = active, name = "Sample Folk", archetype = "oddball_resident", kind = "resident",
    identity = { forename = "Sample", surname = "Folk", gender = "female" }, rooms = { kitchen = true },
}, {}))
assert(O.restore(document.oddballs), "reinstall refused the same seeded record")
local readded = assert(O.export())
assert(readded.seeded[active].groupId == absent.seeded[active].groupId
    and readded.seeded[active].day == absent.seeded[active].day
    and readded.seeded[active].original[1] == absent.seeded[active].original[1]
    and readded.seeded[active].original[2] == absent.seeded[active].original[2]
    and readded.retired[retired] == absent.retired[retired], "reinstall mutated opaque entries")
local accepted, reason = O.restore({ version = 1, seeded = {}, retired = { broken_stock = "gone" } })
assert(accepted == false and reason == "invalid_oddball_retired_record",
    "unknown stock key was not quarantined")
SC_TEST_REPORT = "FOLK_ORPHAN_LEDGER_PASS stock_isolation=true exact_sidecar_round_trip=true unknown_stock_quarantined=true"
