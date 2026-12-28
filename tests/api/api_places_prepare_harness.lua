-- SPDX-License-Identifier: MIT
local W, SC = LFPlaceTest, LivingFellows
local addon, other = W.addon("places.one"), W.addon("places.two")
local review = W.addon("places.review")
local extras = { W.addon("places.three"), W.addon("places.four"), W.addon("places.five") }
assert(addon.notes.define { name = "letter", title = "A note", text = "Meet me at the farm." })
local seen, foreign = {}, 0
assert(addon.events.on("place.found", function(event) seen[#seen + 1] = event end))
assert(other.events.on("place.found", function() foreign = foreign + 1 end))
local reviewSeen = {}
assert(review.events.on("place.found", function(event) reviewSeen[#reviewSeen + 1] = event end))
LFGuideExamples.prepare_place()
W.start()

local house = W.house(100, 100, { "kitchen", "bedroom", "garage" })
local floorKinds = { { note = "letter", room = "kitchen" }, { item = "Base.Axe", room = "garage", inside = true },
    { body = { gender = "female", outfit = "Farmer", items = { "Base.Pen" } }, room = "bedroom" },
    { blood = 12, at = { x = 103, y = 105, z = 0 } }, { item = "Base.Torch", room = "bedroom", inside = true },
    { item = "Base.Pen", at = { x = 104, y = 105, z = 0 }, inside = true },
    { item = "Base.Saw", room = "garage", inside = true } }
local order = { name = "case", place = house.id, things = floorKinds }
local garage = W.square(102, 100, 0)
garage.blocked = true
local shelf = W.cupboard(garage, 1)
local secondShelf = W.cupboard(W.square(102, 101, 0), 1)
assert(addon.places.prepare(order))
assert(addon.places.prepare(order) and addon.places.prepareStatus("case") == "pending")
local ok, reason = addon.places.prepare { name = "case", place = house.id, things = { { blood = 1, room = "bedroom" } } }
assert(not ok and reason == "place_taken")
ok, reason = other.places.prepare(order)
assert(not ok and reason == "place_taken")
assert(other.places.prepareStatus("case") == nil)

W.unloaded = true
W.pulse()
W.unloaded, W.seeAll = false, true
W.pulse()
assert(#W.things == 0 and addon.places.prepareStatus("case") == "pending")
W.seeAll = false
garage.visible, W.square(102, 101, 0).visible = true, true
W.pulse()
assert(#W.things == 0 and addon.places.prepareStatus("case") == "pending", "wait for the requested cupboard to be out of sight")
garage.visible, W.square(102, 101, 0).visible = false, false
W.absent = { ["places.one"] = true }
W.reload()
W.pulse()
assert(#W.things == 0 and addon.places.prepareStatus("case") == "pending")
W.absent = nil
W.pulse()
assert(W.bodyDirection == nil, "the body constructor should choose the direction")
assert(addon.places.prepareStatus("case") == "placed" and #W.things == 7)
assert(W.things[1].item.name == "A note" and W.things[1].square.room == "kitchen")
assert(shelf.items[1] == W.things[2].item and W.things[2].inside)
assert(W.things[3].item.female and W.things[3].item.outfit == "Farmer" and W.things[3].item.reanimate == -1)
assert(W.things[3].item.inventory.items[1].kind == "Base.Pen")
assert(W.things[4].blood == 12 and W.things[4].square.x == 103)
assert(W.things[5].item.kind == "Base.Torch" and W.things[5].square.room == "bedroom" and not W.things[5].inside)
assert(W.things[6].square.x == 104 and not W.things[6].inside)
assert(secondShelf.items[1] == W.things[7].item and W.things[7].inside, "use the second cupboard when the first fills")

local item, note, body = W.things[2].item, W.things[1].item, W.things[3].item
assert(SC.Custody.preparedProtected(body) and SC.Custody.anyLive(item))
assert(SC.Custody.noteProtected(item) and SC.Custody.noteProtected(note, "authored_note_handover", "places.one:letter"))
assert(SC.Custody.noteProtected(item, "authored_note_sort"))
W.reload()
assert(SC.Custody.preparedProtected(body), "the body's custody is lost on reload")
W.player.x, W.player.y = 100, 106
W.square(103, 105, 0).visible = true
W.pulse()
assert(#seen == 0, "blood or a square behind a wall was discovered")
local original = W.things[1].square
W.things[1].square = nil -- A player has already carried the item away.
original.visible = true
W.player.y = 106.01
W.pulse()
assert(#seen == 0, "discovered from more than six metres")
W.player.y = 106
W.pulse()
assert(#seen == 1 and seen[1].name == "case" and seen[1].x == 100 and seen[1].y == 100
    and seen[1].z == 0 and seen[1].gameHour == 25 and foreign == 0)
assert(addon.places.prepareStatus("case") == "found" and not SC.Custody.preparedProtected(body))
assert(not SC.Custody.noteProtected(item) and SC.Custody.noteProtected(note))
W.player = { x = 100, y = 105, z = 0 }
W.reload()
W.pulse()
assert(addon.places.prepareStatus("case") == "found" and #seen == 1 and foreign == 0)
assert(other.places.prepare { name = "own", place = house.id, things = { { blood = 1, room = "garage" } } })

local function exact(x, y) return { x = x, y = y, z = 0 } end
local function single(name, entry, place) return { name = name, place = place, things = { entry } } end
local function invalid(value, path)
    local accepted, why, field = addon.places.prepare(value)
    assert(not accepted and why == "place_invalid" and field == path, tostring(why) .. ": " .. tostring(field) .. " expected " .. path)
end
invalid({ name = "bad", things = {} }, "things")
invalid(single("BAD", { blood = 1, at = exact(100, 110) }), "name")
invalid(single("bad", { item = "Base.Invalid", at = exact(100, 110) }), "things[1].item")
invalid(single("bad", { note = "missing", at = exact(100, 110) }), "things[1].note")
invalid(single("bad", { blood = 0, at = exact(100, 110) }), "things[1].blood")
invalid(single("bad", { blood = 31, at = exact(100, 110) }), "things[1].blood")
invalid(single("bad", { blood = 1, at = { x = 100, y = 110 } }), "things[1].at.z")
invalid(single("bad", { blood = 1, at = exact(100, 110), inside = true }), "things[1].inside")
local empty = W.house(120, 100, { "kitchen", "bedroom" })
invalid(single("bad", { blood = 1, room = "garage" }, empty.id), "things[1].room")
invalid(single("bad", { blood = 1, room = "bedroom", at = exact(100, 110) }, empty.id), "things[1]")
local many = {}
for i = 1, 17 do many[i] = { blood = 1, at = exact(100, 110) } end
invalid({ name = "bad", things = many }, "things")
local bodyItems = {}
for i = 1, 9 do bodyItems[i] = "Base.Pen" end
invalid(single("bad", { body = { gender = "male", items = bodyItems }, at = exact(100, 110) }), "things[1].body.items")
local bodies = {}
for i = 1, 4 do bodies[i] = { body = { gender = "male" }, at = exact(100 + i, 110) } end
invalid({ name = "bad", things = bodies }, "things[4].body")

local function pump(name, status)
    for _ = 1, 14 do if addon.places.prepareStatus(name) == status then break end W.pulse() end
    assert(addon.places.prepareStatus(name) == status, name .. " did not become " .. status)
end
assert(addon.places.prepare(single("burn", { blood = 1, room = "bedroom" }, empty.id)))
W.square(121, 100, 0).burned = true
pump("burn", "failed")
local _, burned = addon.places.prepareStatus("burn")
assert(burned == "home_burned")
assert(addon.places.prepare(single("burn", { blood = 1, at = exact(120, 110) })))
pump("burn", "placed")

assert(addon.places.prepare(single("camp", { blood = 1, room = "kitchen" }, empty.id)))
empty.rejected = "home_in_camp"
pump("camp", "failed")
assert(select(2, addon.places.prepareStatus("camp")) == "home_in_camp")
empty.rejected = nil
assert(addon.places.prepare(single("claimed", { blood = 1, room = "kitchen" }, empty.id)))
empty.rejected = "home_claimed"
pump("claimed", "failed")
assert(select(2, addon.places.prepareStatus("claimed")) == "home_claimed")
empty.rejected = nil

assert(addon.places.prepare(single("vanished", { note = "letter", at = exact(121, 110) })))
local ref = SC.Notes.reference
SC.Notes.reference = function() return nil end
pump("vanished", "failed")
assert(select(2, addon.places.prepareStatus("vanished")) == "note_not_found")
SC.Notes.reference = ref

local fallback = W.house(130, 100, { "kitchen", "bedroom" })
for y = 100, 104 do W.square(130, y, 0).blocked = true end
assert(addon.places.prepare(single("fallback", { item = "Base.Pen", room = "kitchen" }, fallback.id)))
pump("fallback", "placed")
assert(W.things[#W.things].square.x == 131, "a blocked room did not use the nearest room")
for y = 100, 104 do W.square(131, y, 0).blocked = true end
assert(addon.places.prepare(single("blocked", { blood = 1, room = "kitchen" }, fallback.id)))
pump("blocked", "failed")
assert(select(2, addon.places.prepareStatus("blocked")) == "home_no_clear_square")

local begin = #W.things
assert(addon.places.prepare { name = "interrupted", things = { { item = "Base.Pen", at = exact(125, 110) },
    { item = "Base.Axe", at = exact(126, 110) } } })
W.rejectWrite = function(value)
    for _, row in ipairs(value.preparedPlaces or {}) do
        if row.order.name == "interrupted" and #row.receipts == 2 then return true end
    end
end
W.pulse()
assert(#W.things == begin + 1 and addon.places.prepareStatus("interrupted") == "pending")
W.reload()
W.rejectWrite = nil
pump("interrupted", "placed")
assert(#W.things == begin + 2 and W.things[begin + 2].item.kind == "Base.Axe")

W.noZombies = true
assert(addon.places.prepare { name = "no_zombies", things = { { body = { gender = "male" }, at = exact(130, 110) },
    { blood = 2, at = exact(131, 110) } } })
W.pulse()
assert(addon.places.prepareStatus("no_zombies") == "placed", "an omitted body must not delay the remaining effects")
assert(#W.things == begin + 3 and W.things[#W.things].blood == 2)

begin = #W.things
assert(addon.places.prepare { name = "native_stop", things = { { item = "Base.Pen", at = exact(135, 110) },
    { item = "Base.Axe", at = exact(136, 110) }, { item = "Base.Torch", at = exact(137, 110) } } })
W.interrupt = function(square) return square.x == 136 end
W.pulse()
assert(#W.things == begin + 2 and addon.places.prepareStatus("native_stop") == "pending")
W.reload()
W.interrupt = nil
pump("native_stop", "placed")
assert(#W.things == begin + 3 and W.things[#W.things].item.kind == "Base.Torch", "native effect was repeated")

W.house(170, 100, { "kitchen", "bedroom" })
SC.Lifecycle.notify("game.ready", {})
W.drain()
assert(W.data.LF_AddonsV1 and SC.PreparedPlaces.status("yourname.kitchen-letter", "kitchen_letter") == "pending")
W.pulse()
assert(SC.PreparedPlaces.status("yourname.kitchen-letter", "kitchen_letter") == "placed")
local exampleNote = W.things[#W.things]
W.player.x, W.player.y, exampleNote.square.visible = exampleNote.square.x, exampleNote.square.y - 2, true
W.pulse()
assert(SC.PreparedPlaces.status("yourname.kitchen-letter", "kitchen_letter") == "found")
SC.Lifecycle.notify("persistence-after-save")
assert(W.data.LF_AddonsV1.addons["yourname.kitchen-letter"].data.found == true)

local large = W.house(190, 100, { "kitchen" }, { width = 40, height = 40, roomWidth = 16, roomHeight = 10 })
assert(addon.places.prepare(single("large", { blood = 1, room = "kitchen" }, large.id)))
W.pulse()
assert(addon.places.prepareStatus("large") == "pending", "large building did not yield its survey")
pump("large", "placed")

local function discoverOnly(name, thing, x)
    local site = W.house(x, 100, { "kitchen" })
    local spot = W.square(x, 100, 0)
    W.player.x, W.player.y = x - 8, 100
    local count, last = #W.things, #reviewSeen
    assert(review.places.prepare(single(name, thing, site.id)))
    W.pulse()
    assert(review.places.prepareStatus(name) == "placed")
    if thing.blood then
        assert(#W.things == count + 1 and W.things[count + 1].blood == thing.blood)
    else
        assert(#W.things == count, "a body was created with zombies disabled")
        for _, row in ipairs(W.data.LF_AddonsV1.preparedPlaces) do
            if row.order.name == name then
                local point = row.receipts[1]
                assert(point and point.x == x and point.y == 100 and point.z == 0,
                    "an omitted body lost its placement receipt")
            end
        end
    end
    assert(SC.PreparedPlaces.reserves(site.id, "places.two"))
    W.reload()
    spot.visible = true
    W.pulse()
    W.player.x = x - 6
    spot.visible = false
    W.pulse()
    assert(review.places.prepareStatus(name) == "placed" and #reviewSeen == last)
    spot.visible = true
    W.pulse()
    assert(review.places.prepareStatus(name) == "found", name .. " could not be discovered")
    assert(#reviewSeen == last + 1 and reviewSeen[last + 1].name == name and reviewSeen[last + 1].x == x)
    assert(not SC.PreparedPlaces.reserves(site.id, "places.two"))
    W.reload()
    W.pulse()
    assert(review.places.prepareStatus(name) == "found" and #reviewSeen == last + 1)
end
discoverOnly("blood_only", { blood = 4, room = "kitchen" }, 245)
discoverOnly("omitted_body", { body = { gender = "male" }, room = "kitchen" }, 265)

local function surveyWhileVisible(name, x, things)
    local site = W.house(x, 100, { "kitchen" }, { width = 15, height = 15, roomWidth = 12, roomHeight = 10 })
    W.player.x, W.player.y, W.seeAll = x - 8, 100, true
    assert(review.places.prepare { name = name, place = site.id, things = things })
    for _ = 1, 3 do W.pulse() end
    assert(review.places.prepareStatus(name) == "pending")
end

begin = #W.things
surveyWhileVisible("reuse_survey", 285, { { item = "Base.Pen", room = "kitchen" } })
W.pulse()
assert(#W.things == begin and W.squareChecks <= 6, "visible retry read unchosen squares")
W.seeAll = false
W.pulse()
assert(review.places.prepareStatus("reuse_survey") == "placed" and #W.things == begin + 1
    and W.squareChecks <= 6, "hidden choice did not place from the retained survey")

begin = #W.things
surveyWhileVisible("renew_survey", 310, {
    { blood = 1, at = exact(308, 106) }, { item = "Base.Pen", room = "kitchen" },
})
W.square(310, 100, 0).blocked = true
W.pulse()
assert(#W.things == begin and review.places.prepareStatus("renew_survey") == "pending")
W.seeAll = false
W.pulse()
assert(review.places.prepareStatus("renew_survey") == "pending" and W.squareChecks >= 60,
    "blocked choice did not restart the survey")
for _ = 1, 2 do W.pulse() end
assert(review.places.prepareStatus("renew_survey") == "placed" and #W.things == begin + 2
    and W.things[begin + 2].square.x == 311, "the new survey did not choose a usable square")

-- Cold clothing must be requested before any body is committed. Interrupt
-- the second receipt so the next session needs only the second named outfit.
do
    local oldDesc, oldVisuals = SurvivorDesc, ItemVisuals
    local oldZombies, oldReject = W.noZombies, W.rejectWrite
    local calls, descriptors, lists = {}, 0, 0
    SurvivorDesc = { new = function(register)
        descriptors = descriptors + 1
        local desc = { register = register }
        desc.setFemale = function(_, female) desc.female = female end
        desc.getHumanVisual = function()
            return { dressInNamedOutfit = function(_, name, list)
                calls[#calls + 1] = { register = desc.register, female = desc.female, name = name, list = list }
            end }
        end
        return desc
    end }
    ItemVisuals = { new = function()
        lists = lists + 1
        return { number = lists }
    end }
    W.noZombies = false
    local before = #W.things
    assert(review.places.prepare { name = "cold_outfits", things = {
        { body = { gender = "male", outfit = "Police" }, at = exact(340, 105) },
        { body = { gender = "female", outfit = "Nurse" }, at = exact(341, 105) },
        { body = { gender = "male" }, at = exact(342, 105) },
    } })
    local function receipts(value)
        for _, row in ipairs(value.preparedPlaces) do
            if row.order.name == "cold_outfits" then return #row.receipts end
        end
    end
    W.rejectWrite = function(value) return receipts(value) == 2 end
    W.pulse()
    local firstCalls, firstCount, firstReceipts = #calls, #W.things, receipts(W.data.LF_AddonsV1)
    W.pulse()
    local interrupted = #calls == 2 and #W.things == before + 1 and receipts(W.data.LF_AddonsV1) == 1
    W.rejectWrite = oldReject
    W.reload()
    W.pulse()
    local retryCalls, retryCount = #calls, #W.things
    W.pulse()
    SurvivorDesc, ItemVisuals, W.noZombies = oldDesc, oldVisuals, oldZombies
    assert(firstCalls == 2, "request both named outfits before creating bodies")
    assert(firstCount == before and firstReceipts == 0, "yield before writing the first body receipt")
    assert(calls[1].name == "Police" and calls[1].female == false
        and calls[2].name == "Nurse" and calls[2].female == true, "use the requested gender for each outfit")
    assert(interrupted, "do not request outfits again on the next update")
    assert(retryCalls == 3 and calls[3].name == "Nurse" and calls[3].female == true and retryCount == before + 1,
        "reload must warm only the unreceipted outfit")
    assert(#calls == 3 and lists == 3 and descriptors == 3, "skip bodies without a named outfit")
    for index, call in ipairs(calls) do
        assert(call.register == false and call.list and call.list.number == index,
            "use unregistered descriptors and fresh item visuals")
    end
    assert(review.places.prepareStatus("cold_outfits") == "placed" and #W.things == before + 3
        and W.things[before + 1].item.outfit == "Police" and W.things[before + 2].item.outfit == "Nurse"
        and W.things[before + 3].item.outfit == nil, "finish each body once after outfit preparation")
end

local function filler(handle, index)
    return handle.places.prepare(single("slot" .. index, { blood = 1, at = exact(4000, 4000) }))
end
local count = 0
for i = 1, 32 do if filler(addon, i) then count = count + 1 end end
local accepted, why = filler(addon, 33)
assert(count == 21 and not accepted and why == "prepare_limit_reached", "per-owner limit is not 32: " .. tostring(why))
for _, handle in ipairs(extras) do
    for i = 1, 32 do if filler(handle, i) then count = count + 1 end end
end
accepted, why = other.places.prepare(single("full", { blood = 1, at = exact(4000, 4000) }))
assert(not accepted and why == "prepare_limit_reached", "the full world gave " .. tostring(why))
assert(#W.data.LF_AddonsV1.preparedPlaces == 128, "world limit is not 128")
W.data.LF_AddonsV1.preparedPlaces[1] = { version = 0 }
W.reload()
assert(addon.places.prepareStatus("case") == nil and addon.places.prepareStatus("interrupted") == "placed")
SC_TEST_REPORT = "API_PLACES_PREPARE_PASS"
