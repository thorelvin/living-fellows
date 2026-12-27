-- SPDX-License-Identifier: MIT
-- The saved endings of add-on escorts and standoffs, through SCApiSave's own
-- world field.
local SC = LivingFellows
local Endings, Host = SC.AddonEndings, SC.ApiHost
local store, writes, logs = { LF_AddonsV1 = { schema = 1, addons = {} } }, 0, {}
function isClient() return false end
function ModData.get(key) return store[key] end
function ModData.add(key, value) store[key], writes = value, writes + 1 end
function print(line) logs[#logs + 1] = line end

local function check(value, message) assert(value, "addon endings: " .. message) end
local function is(outcome, reason, owner, handle)
    local state, why = Endings.get(owner, handle)
    return state == outcome and why == reason
end
local function reload()
    Endings.reset()
    Endings.start()
end
local function saved() return store.LF_AddonsV1.endings end

-- Nothing is written before this world's list has been read.
Endings.bindHost(Host.save.field("endings", Endings.limits))
Endings.remember("one", "lf-escort:0:1", "arrived")
check(writes == 0 and is("arrived", nil, "one", "lf-escort:0:1"), "an ending before the start stays in memory")
reload()
check(writes == 0 and saved() == nil and Endings.get("one", "lf-escort:0:1") == nil, "a new world starts empty")

Endings.remember("one", "lf-escort:1:1", "timed_out", "time_limit")
Endings.remember("one", "lf-standoff:1:1", "paid")
check(#saved() == 2, "each ending is saved at once")
reload()
check(is("timed_out", "time_limit", "one", "lf-escort:1:1") and is("paid", nil, "one", "lf-standoff:1:1"),
    "both are known after a reload")
check(Endings.get("two", "lf-escort:1:1") == nil, "only by their own add-on")
Endings.remember("one", "lf-escort:1:1", "died", "person_died")
check(#saved() == 2 and is("died", "person_died", "one", "lf-escort:1:1"), "one handle has one ending")

Endings.remember("two", "lf-escort:1:1", "arrived")
check(is("died", "person_died", "one", "lf-escort:1:1"), "a duplicate cannot overwrite another owner")
local active = { ["lf-escort:1:2"] = true }
SC.Persistence = { pendingHold = function(kind, owner, handle)
    if kind == "escort" and owner == nil and handle == "lf-escort:1:3" then return {} end
end }
check(Endings.nextSerial("escort", "lf-escort:1:", 0, active) == 4, "skip saved, active and pending handles")
SC.Persistence = nil

-- 32 of each kind per add-on, 320 in all.
for index = 2, 33 do Endings.remember("one", "lf-escort:1:" .. index, "arrived") end
check(Endings.get("one", "lf-escort:1:1") == nil and is("arrived", nil, "one", "lf-escort:1:2")
    and is("paid", nil, "one", "lf-standoff:1:1"), "the 33rd escort drops the first and no standoff")
for owner = 1, 9 do
    for index = 1, 32 do Endings.remember("many" .. owner, "lf-escort:" .. (owner + 1) .. ":" .. index, "arrived") end
end
check(#saved() == 320 and Endings.get("one", "lf-standoff:1:1") == nil, "past 320 the oldest of all goes")
local quiet = #logs
reload()
check(#logs == quiet and #saved() == 320 and is("arrived", nil, "many9", "lf-escort:10:32")
    and is("arrived", nil, "one", "lf-escort:1:2"), "a full list loads whole")

-- Damaged rows are skipped one by one.
local function damaged(row, label)
    store.LF_AddonsV1.endings = { row, { owner = "one", handle = "lf-escort:9:9", state = "arrived" } }
    quiet = #logs
    reload()
    check(#logs == quiet + 1 and string.find(logs[#logs], "skipped damaged entry 1", 1, true)
        and is("arrived", nil, "one", "lf-escort:9:9"), label)
end
damaged({ owner = "one", handle = "lf-escort:1:1", state = "arrived", extra = 1 }, "a field it doesn't know")
damaged({ handle = "lf-escort:1:1", state = "arrived" }, "no owner")
damaged({ owner = "one", handle = "escort", state = "arrived" }, "a foreign handle")
damaged({ owner = "one", handle = "lf-move:1:1", state = "arrived" }, "an unrelated operation")
damaged({ owner = "one", handle = "lf-standoff:1:1", state = "pending" }, "a pending scene has no ending")
damaged({ owner = "one", handle = "lf-escort:1:1", state = "paid" }, "payment cannot end an escort")
damaged({ owner = "one", handle = "lf-standoff:1:1", state = "arrived" }, "arrival cannot end a standoff")
damaged({ owner = "one", handle = "lf-escort:1:1", state = "Not a state" }, "a foreign state")
damaged({ owner = "one", handle = "lf-escort:1:1", state = "died", reason = 4 }, "a reason that isn't text")
damaged({ owner = "one", handle = "lf-escort:1:1", state = "died", reason = {} }, "a nested reason")
damaged("arrived", "a row that isn't a table")
store.LF_AddonsV1.endings = { { owner = "one", handle = "lf-escort:9:9", state = "arrived" },
    { owner = "two", handle = "lf-escort:9:9", state = "died" } }
reload()
check(is("arrived", nil, "one", "lf-escort:9:9") and Endings.get("two", "lf-escort:9:9") == nil,
    "a handle belongs to the first")

-- A list that can't be read is left as it is; this session still remembers.
local unknown = { [1] = {}, [5] = {} }
store.LF_AddonsV1.endings, quiet = unknown, #logs
reload()
local count = writes
Endings.remember("one", "lf-escort:4:1", "arrived")
check(#logs == quiet + 1 and saved() == unknown and writes == count
    and is("arrived", nil, "one", "lf-escort:4:1"), "an unreadable list is never overwritten")

SC_TEST_REPORT = "API_ADDON_ENDINGS_PASS"
