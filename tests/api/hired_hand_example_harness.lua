-- SPDX-License-Identifier: MIT
local T = HiredTest
local function check(condition, message)
    T.checks = (T.checks or 0) + 1
    assert(condition, "Hired Hand " .. T.checks .. ": " .. message)
end
local function clone(value)
    if type(value) ~= "table" then return value end
    local copy = {}
    for k,v in pairs(value) do copy[k] = clone(v) end
    return copy
end
local notice = T.item("LFExampleHiredHand.HiringNotice")
local second = T.item("LFExampleHiredHand.HiringNotice")
local wrong = T.item("Base.SheetPaper2")
local menu = { options = {} }
function menu:addOption(label, item, apply)
    self.options[#self.options + 1] = { label = label, item = item, apply = apply }
end
T.menu(1, menu, { notice })
T.menu(0, menu, { wrong })
check(#menu.options == 0, "notice menu accepted the wrong player or item")
T.menu(0, menu, { { items = { notice } }, second })
check(#menu.options == 1 and menu.options[1].label == "Post hiring notice", "normal inventory selection did not expose the approved action")
menu.options[1].apply(notice)
menu.options[1].apply(second)
check(not T.inventory:contains(notice) and T.inventory:contains(second), "posting did not consume exactly one notice")
check(T.save.capture().due == 13, "notice did not retain its game-hour deadline")
T.now = 12.999
T.update()
check(#T.requests == 0, "Nora arrived before the deadline")
local waiting = clone(T.save.capture())
T.save.restore(waiting)
T.now = 13
T.player.x = 100
T.update()
check(#T.requests == 0, "arrival ignored an unloaded notice location")
T.player.x = 3
T.update()
T.update()
local request = T.requests[1]
check(#T.requests == 1 and request.how == "walk_in" and request.key == "nora_pike"
    and request.weapon.type == "Base.Hammer" and request.identity.background == "carpenter"
    and request.identity.forename == "Nora" and request.identity.surname == "Pike", "wrong native request shape or duplicate request")
local pending = clone(T.save.capture())
T.save.restore(pending)
T.update()
check(T.save.capture().request == 7 and #T.requests == 1, "cold pending state spawned a duplicate")
T.id, T.status, T.now = "sc-nora", "spawned", 14
T.person = { id = T.id, source = "example.hired-hand", key = "nora_pike", alive = true, recruited = true, x = 35, y = 5, z = 0 }
T.events["spawn.finished"]({ source = "foreign", request = 7, key = "nora_pike", outcome = "spawned", id = T.id })
check(T.save.capture().request == 7, "foreign arrival modified contract time")
T.events["spawn.finished"]({ source = "example.hired-hand", request = 7, key = "nora_pike", outcome = "spawned", id = T.id })
T.update()
check(T.save.capture().ends == 86 and #T.voices == 0, "contract time or arrival greeting happened too early")
T.person.x = 4
T.update()
T.update()
check(T.voices[1] == "arrival" and #T.voices == 1, "nearby arrival greeting did not run once")
local open = T.item("Base.TinnedBeansOpen")
check(not T.interaction.available(T.id), "an opened can was accepted as payment")
local sealed = T.item("Base.TinnedBeans")
check(T.interaction.label == "Pay another day" and T.interaction.available(T.id), "valid canned payment is missing")
T.interaction.run("sc-foreign")
check(T.inventory:contains(sealed), "another companion took payment")
T.interaction.run(T.id)
T.interaction.run(T.id)
check(T.save.capture().ends == 110 and not T.inventory:contains(sealed) and T.inventory:contains(open)
    and T.voices[2] == "payment" and #T.voices == 2, "payment must consume one exact closed can and add 24 game hours once")
local hired = clone(T.save.capture())
T.save.restore(hired)
T.now = 109.99
T.update()
check(#T.leave == 0 and T.save.capture().id == "sc-nora", "cold recovery reset the owner or extended deadline")
T.now = 110
T.update()
check(#T.leave == 1 and not T.save.capture().departing and T.voices[3] == "departure", "unavailable ordinary dismissal did not retain its state")
T.departureAllowed = true
T.update()
T.update()
check(#T.leave == 2 and T.leave[2].id == "sc-nora" and T.save.capture().departing and #T.voices == 3,
    "ordinary dismissal did not commit once or the farewell repeated")
T.id, T.fate = nil, "left"
T.events["companion.left"]({ companion = "sc-nora", reason = "sent_away" })
T.menu(0, menu, { second })
check(#menu.options == 2 and not T.save.capture().id, "finished contract could not accept a second notice")
SC_TEST_REPORT = "API13_HIRED_HAND_PASS checks=" .. T.checks
