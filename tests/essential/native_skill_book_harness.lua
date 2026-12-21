-- SPDX-License-Identifier: MIT
-- The installed game's ISReadABook owns timing, pages, and XP multipliers.
local SC = LivingFellows
local f, native = SC.TestFixture, SC.NativeActions
local checks = 0
local function check(value, reason)
    checks = checks + 1
    assert(value, "native skill book " .. checks .. ": " .. reason)
end

local perk = "Woodwork"
local fullType = "Base.BookCarpentry1"
SkillBook = { Carpentry = { perk = perk, maxMultiplier1 = 3 } }
CharacterTrait.ILLITERATE = "Illiterate"
CharacterTrait.FAST_READER = "FastReader"
CharacterTrait.SLOW_READER = "SlowReader"
ItemTag = { FAST_READ = "FastRead", NEWSPAPER_READ = "NewspaperRead", PICTURE = "Picture" }
ItemBodyLocation = { EYES = "eyes" }
function getText(key) return key end
function getGameTime()
    return { getMinutesPerDay = function() return 60 end, getMultiplier = function() return 1 end }
end
function getSandboxOptions()
    return { getOptionByName = function()
        return { getValue = function() return 2 end }
    end }
end
function ISBaseTimedAction:setCurrentTime(value) self.initialTime = value end
function ISBaseTimedAction:getJobDelta() return self.testDelta or 0 end

local function actor(id, x)
    local value = f.actor(id, x, 4, {})
    value.pageCounts, value.multipliers, value.sounds = {}, {}, {}
    local nativeActions = {}
    function nativeActions:add(action) self[#self + 1] = action end
    function nativeActions:contains(action)
        for _, candidate in ipairs(self) do if candidate == action then return true end end
        return false
    end
    function nativeActions:remove(action)
        for index, candidate in ipairs(self) do
            if candidate == action then table.remove(self, index); return end
        end
    end
    function nativeActions:isEmpty() return #self == 0 end
    value.characterActions = nativeActions
    function value:getCharacterActions() return self.characterActions end
    function value:getPlayerNum() return 3 end
    function value:isTimedActionInstant() return false end
    function value:isSitting() return false end
    function value:tooDarkToRead() return false end
    function value:getWornItems() return { getItem = function() end } end
    function value:getAlreadyReadPages(kind) return self.pageCounts[kind] or 0 end
    function value:setAlreadyReadPages(kind, pages) self.pageCounts[kind] = pages end
    function value:getXp() return { getMultiplier = function(_, skill) return self.multipliers[skill] or 0 end } end
    function value:setReading(reading) self.reading = reading end
    function value:reportEvent(event) self.lastEvent = event end
    function value:playSound(sound) self.sounds[#self.sounds + 1] = sound end
    return value
end

local reader, other = actor("reader", 4), actor("other", 5)
local inventory = reader:getInventory()
function inventory:setDrawDirty(enabled) self.drawDirty = enabled end
local function book()
    local item = f.item(fullType, "Literature", {})
    function item:getSkillTrained() return "Carpentry" end
    function item:getNumberOfPages() return 220 end
    function item:getLvlSkillTrained() return 1 end
    function item:getMaxLevelTrained() return 2 end
    function item:getAlreadyReadPages() return self.pages or 0 end
    function item:setAlreadyReadPages(value) self.pages = value end
    function item:setJobDelta(value) self.delta = value end
    function item:setJobType(value) self.job = value end
    function item:getReadType() end
    function item:getLearnedRecipes() end
    function item:hasModData() return false end
    return item
end
local exact, duplicate = book(), book()
inventory:AddItem(exact)
inventory:AddItem(duplicate)
local weapon, torch = f.item("Base.Axe", "Weapon"), f.item("Base.HandTorch", "Item")
inventory:AddItem(weapon)
inventory:AddItem(torch)
reader:setPrimaryHandItem(weapon)
reader:setSecondaryHandItem(torch)
reader:setAlreadyReadPages(fullType, 22)

local multipliers, observations, completions = {}, {}, 0
function addXpMultiplier(helper, skill, value, low, high)
    assert(helper == reader and skill == perk and low == 1 and high == 2)
    helper.multipliers[skill] = value
    multipliers[#multipliers + 1] = value
end
function sendSyncPlayerFields(helper)
    assert(helper == reader, "stock sync must belong to the reader")
end
function syncItemFields(helper, item)
    assert(helper == reader and item == exact, "stock sync must belong to one item")
    completions = completions + 1
end
local function start(job)
    local okay, reason, duration = SC_TEST_NATIVE_STARTERS.startSkillBookReading(reader, {
        item = exact,
        jobId = job,
        activity = {},
        validate = function() return true end,
        observe = function(actor, item, phase)
            assert(actor == reader and item == exact)
            observations[#observations + 1] = { phase = phase, pages = actor:getAlreadyReadPages(fullType) }
            return true
        end,
    })
    check(okay and duration and duration > 0, "exact stock reading starts: " .. tostring(reason))
    local current = ISTimedActionQueue.getTimedActionQueue(reader).current
    check(current.Type == "ISReadABook" and current.character == reader and current.item == exact,
        "reader's queue contains the actual pinned stock action")
    return current, duration
end

local action, duration = start("book-interrupt")
check(reader.reading and reader.lastAnimation == CharacterActionAnims.Read and reader.lastEvent == "EventRead"
    and action.secondaryModel == exact and reader.sounds[1] == "OpenBook", "stock reading takes the real pose and exact book")
check(action.startPage == 22 and action.initialTime == duration * 0.1,
    "stock timer begins at the actor's existing page")
action.testDelta = 0.32
action:update()
action:update()
check(reader:getAlreadyReadPages(fullType) == 70 and exact:getAlreadyReadPages() == 70
    and other:getAlreadyReadPages(fullType) == 0 and duplicate:getAlreadyReadPages() == 0,
    "native update credits only the exact reader and physical book")
check(#observations == 1 and observations[1].phase == "active" and observations[1].pages == 70
    and #multipliers == 1 and math.abs(multipliers[1] - 0.9) < 0.0001,
    "a repeated tick at the same native page cannot duplicate the progress or multiplier")

local queue = ISTimedActionQueue.getTimedActionQueue(reader)
local foreign = ISBaseTimedAction.new(ISBaseTimedAction, reader)
function foreign:start() self.startedByQueue = true end
queue.queue[2] = foreign
function queue:onCompleted(completed)
    self:removeFromQueue(completed)
    self.current = self.queue[1]
    if self.current then self.current:begin() end
end
check(native.cancelWork(reader, "survival_priority"), "cancel the exact book in flight")
check(queue.current == foreign and queue.queue[1] == foreign and foreign.startedByQueue
    and reader.characterActions:contains(foreign.action), "foreign successor actually starts under the original queue")
check(not reader.reading and exact.delta == 0 and reader.sounds[#reader.sounds] == "CloseBook"
    and observations[2].phase == "interrupted" and observations[2].pages == 70,
    "owned cancellation closes the stock pose and publishes the earned pages")
action.testDelta = 0.95
action:update()
check(not action:complete() and completions == 0 and #multipliers == 1
    and reader:getAlreadyReadPages(fullType) == 70 and exact:getAlreadyReadPages() == 70,
    "a late engine callback cannot complete or discard an interrupted reading")
check(reader:getPrimaryHandItem() == weapon and reader:getSecondaryHandItem() == torch
    and exact:getContainer() == inventory, "the exact equipped weapons and book remain owned")
foreign:perform()

action, duration = start("book-finish")
check(action.startPage == 70 and action.initialTime == duration * (70 / 220),
    "reopening uses the stock start time derived from the retained page")
action.testDelta = 0.99
action:update()
check(reader:getAlreadyReadPages(fullType) == 217 and #multipliers == 2, "final native update stays three pages short")
check(action:complete() and action:complete(), "only one stock completion reaches terminal verification")
action:perform()
check(native.workActionStatus(reader, "book-finish") == "completed" and native.finishWork(reader),
    "proven completion releases the native work owner")
check(reader:getAlreadyReadPages(fullType) == 220 and exact:getAlreadyReadPages() == 220
    and other:getAlreadyReadPages(fullType) == 0 and duplicate:getAlreadyReadPages() == 0,
    "last stock page reaches the exact actor ledger without crediting another book or actor")
check(completions == 1 and #multipliers == 3 and multipliers[3] == 3
    and observations[#observations].phase == "completed" and observations[#observations].pages == 220,
    "the exact stock finish applies and publishes final pages and multiplier once")
check(not reader.reading and reader:getPrimaryHandItem() == weapon and reader:getSecondaryHandItem() == torch
    and exact:getContainer() == inventory, "completion leaves the hands and book ownership intact")
SC_TEST_REPORT = "Stock skill-book queue and progress: " .. checks .. " checks"
