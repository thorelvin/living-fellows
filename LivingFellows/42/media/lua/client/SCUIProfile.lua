-- SPDX-License-Identifier: MIT
LivingFellows = LivingFellows or {}
local Profile = {}
LivingFellows.UIProfile = Profile

local keys = { ["expedition-presets"] = true, ["panel-layout"] = true }
local schema = 1
local maxRecords = 24
local maxLineLength = 1024
local maxGeneration = 999999999

function Profile.fields(line)
    local fields = {}
    local start = 1
    while true do
        local tab = line:find("\t", start, true)
        if not tab then
            fields[#fields + 1] = line:sub(start)
            return fields
        end
        fields[#fields + 1] = line:sub(start, tab - 1)
        start = tab + 1
    end
end

local function unsigned(value, limit)
    if type(value) ~= "string" or not value:match("^%d+$") then return nil end
    local number = tonumber(value)
    if number and number <= limit then return number end
end

-- Detect damaged text even when its field values still look valid.
local function checksum(text)
    local value = 1
    for i = 1, #text do value = (value * 31 + text:byte(i)) % 2147483647 end
    return tostring(value)
end

local function readLines(store, path, key)
    local reader
    local ok, lines, state = pcall(function()
        reader = store:reader(path)
        if not reader then
            return nil, store:exists(path) and "damaged" or "missing"
        end
        local first = reader:readLine()
        if not first or #first > maxLineLength then return nil, "damaged" end
        local header = Profile.fields(first)
        local version = unsigned(header[3], maxGeneration)
        if header[1] == "LF_PROFILE" and header[2] == key and version and version > schema then
            return nil, "future"
        end
        local result = { first }
        for _ = 1, maxRecords + 2 do
            local line = reader:readLine()
            if line == nil then return result end
            if #line > maxLineLength then return nil, "damaged" end
            result[#result + 1] = line
        end
        return nil, "damaged"
    end)
    local closed = not reader or pcall(function() reader:close() end)
    if not ok or not closed then return nil, "damaged" end
    return lines, state
end

local function readCopy(dataset, slot)
    local lines, state = readLines(dataset.store, dataset.paths[slot], dataset.key)
    if not lines then return nil, state end
    local header = Profile.fields(lines[1] or "")
    if #header ~= 4 or header[1] ~= "LF_PROFILE" or header[2] ~= dataset.key then
        return nil, "damaged"
    end
    local version = unsigned(header[3], maxGeneration)
    local generation = unsigned(header[4], maxGeneration)
    if version ~= schema or not generation or generation == 0 or #lines < 2 then
        return nil, "damaged"
    end
    local footer = Profile.fields(lines[#lines])
    if #footer ~= 4 or footer[1] ~= "END" or unsigned(footer[2], maxGeneration) ~= generation
        or unsigned(footer[3], maxRecords) ~= #lines - 2 then
        return nil, "damaged"
    end
    local records = {}
    for i = 2, #lines - 1 do records[#records + 1] = lines[i] end
    local payload = table.concat(records, "\n")
    if footer[4] ~= checksum(payload) then return nil, "damaged" end
    local ok, data = pcall(dataset.decode, records)
    if not ok or type(data) ~= "table" then return nil, "damaged" end
    return { slot = slot, generation = generation, data = data, records = payload }, "ok"
end

-- Build 42.22 stores Lua profile files in the user's Lua cache. Keep the
-- same fixed filenames and transaction checks used with native mod storage.
local legacyStore = {}
function legacyStore:exists(path) return cacheFileExists("Lua/" .. path) end
function legacyStore:reader(path) return getFileReader(path, false) end
function legacyStore:writer(path) return getFileWriter(path, true, false) end

local Dataset = {}
Dataset.__index = Dataset

function Dataset:get()
    if not self.state then
        -- Resolve the owner from this Living Fellows Lua file.
        if type(getModStorage) == "function" then
            local ok, store = pcall(function() return getModStorage() end)
            if ok then self.store = store end
        elseif type(getFileReader) == "function" and type(getFileWriter) == "function"
            and type(cacheFileExists) == "function" then
            self.store = legacyStore
        end
        if not self.store then
            self.state = "unavailable"
        else
            local first, firstState = readCopy(self, 1)
            local second, secondState = readCopy(self, 2)
            self.current = first or second
            if first and second and second.generation > first.generation then self.current = second end
            if firstState == "future" or secondState == "future" then
                self.state = "future"
            elseif firstState == "damaged" or secondState == "damaged" then
                self.state = self.current and "recovered" or "damaged"
            else
                self.state = self.current and "ok" or "missing"
            end
        end
    end
    return self.current and self.current.data or nil, self.state
end

function Dataset:save(data)
    local _, state = self:get()
    if state == "unavailable" or state == "damaged" or state == "future" then return nil, state end
    local ok, records = pcall(self.encode, data)
    if not ok or type(records) ~= "table" or #records > maxRecords then return nil, "write" end
    for _, line in ipairs(records) do
        if type(line) ~= "string" or #line > maxLineLength or line:find("[\r\n]") then
            return nil, "write"
        end
    end
    local decodes, validated = pcall(self.decode, records)
    if not decodes or type(validated) ~= "table" then return nil, "write" end

    local payload = table.concat(records, "\n")
    if state == "ok" and self.current.records == payload then return true end
    local generation = self.current and (self.current.generation + 1) or 1
    if generation > maxGeneration then return nil, "write" end
    local slot = self.current and (3 - self.current.slot) or 1
    local lines = { table.concat({ "LF_PROFILE", self.key, schema, generation }, "\t") }
    for _, line in ipairs(records) do lines[#lines + 1] = line end
    lines[#lines + 1] = table.concat({ "END", generation, #records, checksum(payload) }, "\t")

    local writer
    local written = pcall(function()
        writer = self.store:writer(self.paths[slot])
        assert(writer):write(table.concat(lines, "\n") .. "\n")
    end)
    local closed = writer and pcall(function() writer:close() end)
    if not written or not closed then return nil, "write" end
    -- The native text writer can suppress I/O errors. Verify the full generation on disk.
    local copy = readCopy(self, slot)
    if not copy or copy.generation ~= generation or copy.records ~= payload then return nil, "write" end
    self.current = copy
    self.state = "ok"
    return true
end

function Profile.dataset(key, encode, decode)
    assert(keys[key], "Unknown UI profile dataset")
    local prefix = "lf-profile-v1-" .. key
    return setmetatable({
        key = key, encode = encode, decode = decode,
        paths = { prefix .. "-a.txt", prefix .. "-b.txt" },
    }, Dataset)
end
