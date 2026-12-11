-- SPDX-License-Identifier: MIT
local Profile = LivingFellows.UIProfile
local files = {}
local available = true
local reads, writes = 0, 0
local fault

local storage = {}
function storage:exists(path) return files[path] ~= nil end
function storage:reader(path)
    reads = reads + 1
    local file = files[path]
    if file == nil then return nil end
    local offset = 1
    return {
        readLine = function()
            if offset > #file then return nil end
            local stop = file:find("\n", offset, true) or (#file + 1)
            local line = file:sub(offset, stop - 1)
            offset = stop + 1
            return line
        end,
        close = function() end,
    }
end
function storage:writer(path)
    writes = writes + 1
    if fault == "open" then return nil end
    files[path] = ""
    return {
        write = function(_, value)
            if fault == "truncate" then
                local footer = value:find("END\t", 1, true)
                value = value:sub(1, footer - 1)
            elseif fault == "mismatch" then
                value = value:gsub("beta", "other")
            end
            files[path] = value
        end,
        close = function() end,
    }
end
function getModStorage() return available and storage or nil end

-- The shared adapter works with each feature's own portable record schema.
local function encode(data) return { "value\t" .. data.value } end
local function decode(records)
    if #records ~= 1 then return nil end
    local fields = Profile.fields(records[1])
    if #fields ~= 2 or fields[1] ~= "value" or fields[2] == "" then return nil end
    return { value = fields[2] }
end
local function new(key)
    return Profile.dataset(key or "expedition-presets", encode, decode)
end
local function expect(dataset, expectedValue, expectedState)
    local data, state = dataset:get()
    assert((data and data.value) == expectedValue, "unexpected committed data")
    assert(state == expectedState, "expected " .. expectedState .. ", got " .. tostring(state))
end

local fields = Profile.fields("\tvalue\t\t")
assert(#fields == 4 and fields[1] == "" and fields[2] == "value" and fields[3] == "" and fields[4] == "")

local a = "lf-profile-v1-expedition-presets-a.txt"
local b = "lf-profile-v1-expedition-presets-b.txt"
local current = new()
expect(current, nil, "missing")
expect(current, nil, "missing")
assert(reads == 2 and writes == 0)
assert(current:save({ value = "alpha" }))
expect(current, "alpha", "ok")
assert(files[a] and not files[b])
assert(current:save({ value = "alpha" }))
assert(reads == 3 and writes == 1)
assert(current:save({ value = "beta" }))
assert(files[b] and writes == 2)
expect(new(), "beta", "ok")

fault = "truncate"
local saved, reason = current:save({ value = "gamma" })
assert(not saved and reason == "write")
expect(current, "beta", "ok")
local recovered = new()
expect(recovered, "beta", "recovered")
fault = nil
assert(recovered:save({ value = "gamma" }))
expect(new(), "gamma", "ok")

fault = "mismatch"
saved, reason = recovered:save({ value = "beta" })
assert(not saved and reason == "write")
expect(recovered, "gamma", "ok")
expect(new(), "gamma", "recovered")
fault = "open"
saved, reason = recovered:save({ value = "beta" })
assert(not saved and reason == "write")
expect(recovered, "gamma", "ok")
fault = nil
assert(recovered:save({ value = "beta" }))

local prior = files[a]
files[b] = "LF_PROFILE\texpedition-presets\t2\t5\n" .. string.rep("future record\n", 40)
local future = new()
expect(future, "gamma", "future")
saved, reason = future:save({ value = "blocked" })
assert(not saved and reason == "future" and files[a] == prior and files[b]:find("\t2\t", 1, true))

files[a], files[b] = "invalid", "also invalid"
local damaged = new()
expect(damaged, nil, "damaged")
saved, reason = damaged:save({ value = "blocked" })
assert(not saved and reason == "damaged" and files[a] == "invalid" and files[b] == "also invalid")

local layout = new("panel-layout")
expect(layout, nil, "missing")
assert(layout:save({ value = "separate" }))
expect(new("panel-layout"), "separate", "ok")
local function legacyPath(path)
    assert(path == a or path == b, "legacy profile storage uses bounded filenames")
end
function cacheFileExists(cachePath)
    assert(cachePath:sub(1, 4) == "Lua/")
    local path = cachePath:sub(5)
    legacyPath(path)
    return storage:exists(path)
end
function getFileReader(path, create)
    legacyPath(path)
    assert(create == false)
    return storage:reader(path)
end
function getFileWriter(path, create, append)
    legacyPath(path)
    assert(create == true and append == false)
    return storage:writer(path)
end

available = false
local unavailable = new()
expect(unavailable, nil, "unavailable")
saved, reason = unavailable:save({ value = "blocked" })
assert(not saved and reason == "unavailable")
getModStorage = nil

files[a], files[b] = nil, nil
local stable = new()
expect(stable, nil, "missing")
assert(stable:save({ value = "stable" }))
expect(new(), "stable", "ok")
files[b] = "damaged"
expect(new(), "stable", "recovered")
local readFile = getFileReader
getFileReader = function(path, create)
    if path == a then return nil end
    return readFile(path, create)
end
expect(new(), nil, "damaged")
getFileReader, getFileWriter, cacheFileExists = nil, nil, nil

print("SC_UI_PROFILE_TESTS_PASS")
