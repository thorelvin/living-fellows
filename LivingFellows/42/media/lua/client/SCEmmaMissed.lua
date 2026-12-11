-- SPDX-License-Identifier: MIT
-- One bounded write on an explicit misunderstood input; no service or upload.
LivingFellows = LivingFellows or {}
local SC = LivingFellows
SC.EmmaMissed = SC.EmmaMissed or {}
local Log = SC.EmmaMissed
local fileIndex,count,initialized,failed=1,0,false,false
local scopedPaths = { "emma_missed_a.txt", "emma_missed_b.txt" }
local legacyPaths = { "LivingFellows/emma_missed_a.txt", "LivingFellows/emma_missed_b.txt" }
local misses={fallback=true,fallback_echo=true,did_you_mean=true}
local private={remember=true,callme=true,forget=true,care=true,care_check=true,care_gentle=true,comfort=true,
    recall=true,notes=true}
local function enabled(scoped)
    local preference = SC.UserOptions and SC.UserOptions.get and SC.UserOptions.get("emmaMissedLog")
    if scoped then return preference == true end
    return preference ~= false
end
local function clean(raw)
    return tostring(raw or ""):gsub("[^ -~]"," "):gsub("%s+"," "):sub(1,160)
end
local function readCount(storage, path)
    local reader
    local okay, count = pcall(function()
        if storage then
            reader = storage:reader(path)
            if not reader and storage:exists(path) then error("Could not read missed-input log") end
        elseif type(getFileReader) == "function" then
            reader = getFileReader(path, false)
        end
        local lines = 0
        while reader and lines < 301 and reader:readLine() do lines = lines + 1 end
        return lines
    end)
    local closed = not reader or pcall(function() reader:close() end)
    if okay and closed then return count end
end
local function write(storage, path, text, append)
    local writer
    local written = pcall(function()
        if storage then
            if append then writer = storage:appender(path) else writer = storage:writer(path) end
        else
            writer = getFileWriter(path, true, append)
        end
        assert(writer):write(text)
    end)
    local closed = writer and pcall(function() writer:close() end)
    return written and closed
end
function Log.record(session,raw,reply,world)
    local id=reply and reply.intent
    local unsafe=private[id] or reply and reply.private or SC.EmmaCare and SC.EmmaCare.quiet(session)
        or SC.EmmaCare and SC.EmmaCare.assess(raw)~=nil
        or clean(raw):lower():find("^remember%s") or clean(raw):lower():find("^call me%s")
    local previous=session.emmaLogPrevious
    local hooks={}
    if not unsafe then
        for key in pairs(reply and reply.hooks or {}) do
            if #hooks<8 and type(key)=="string" then hooks[#hooks+1]=clean(key):sub(1,32) end
        end
        table.sort(hooks)
    end
    session.emmaLogPrevious=not unsafe and {text=clean(raw),allowed=true,
        reply=clean(table.concat(reply and reply.lines or {}," ")),hooks=table.concat(hooks,","),
        previousReply=previous and previous.allowed and previous.reply or ""} or {allowed=false}
    local scoped = type(getModStorage) == "function"
    if unsafe or not enabled(scoped) or failed or (not scoped and type(getFileWriter) ~= "function") then return end
    local text=misses[id] and clean(raw) or nil
    local preceding=previous and previous.allowed and previous.reply or ""
    local precedingHooks=previous and previous.allowed and previous.hooks or ""
    if (id=="did_you_mean_no" or id=="chat_misunderstood") and previous and previous.allowed then
        text=previous.text preceding=previous.previousReply or ""
    end
    if not text then return end
    local storage
    if scoped then
        local okay, result = pcall(getModStorage)
        if not okay or not result then return end
        storage = result
    end
    local paths = scoped and scopedPaths or legacyPaths
    if not initialized then
        fileIndex = 1
        count = readCount(storage, paths[1])
        if not count then return end
        if count >= 300 then
            fileIndex = 2
            count = readCount(storage, paths[2])
            if not count then return end
        end
        initialized = true
    end
    local append=true
    if count>=300 then fileIndex=3-fileIndex;count=0;append=false end
    local stamp="clock unavailable"
    if world and type(world.clock)=="function" then
        local okay,clock=pcall(world.clock)
        if okay and type(clock)=="table" then
            stamp=string.format("%04d-%02d-%02d %02d:%02d",tonumber(clock.year) or 0,
                (tonumber(clock.month) or 0)+1,tonumber(clock.day) or 1,
                tonumber(clock.hour) or 0,tonumber(clock.minute) or 0)
        end
    end
    if write(storage, paths[fileIndex],stamp.." | "..tostring(id).." | "..text.." | previous_reply="..clean(preceding)
        .." | hooks="..clean(precedingHooks).."\n",append) then count=count+1
    else failed=true end
end
function Log.reset() fileIndex,count,initialized,failed=1,0,false,false end
return Log
