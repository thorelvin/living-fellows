-- SPDX-License-Identifier: MIT
-- The Last Broadcast: the radio in the mall that nothing turns off.

local SC, M, B = LivingFellows, LivingFellows.BroadcastMall, LivingFellows.Broadcast
local checks = 0
local function same(a, b, message) checks = checks + 1 assert(a == b, "mall check " .. checks .. ": " .. message .. ": " .. tostring(a) .. " / " .. tostring(b)) end
local world, notes, clock = {}, {}, 0
ModData = { exists = function(key) return world[key] ~= nil end, getOrCreate = function(key) world[key] = world[key] or {} return world[key] end }
SC.GameplayUtil = {
    call = function(target, name, ...) local f = target and target[name] if f then return f(target, ...), true end return nil, false end,
    text = function(_, fallback) return fallback end,
}
local saw, near = 0, nil
SC.BroadcastMarla = { CHANNEL = 146500, beside = function() return near end }
SC.BroadcastEnding = { sawIt = function(record) if record then saw = saw + 1 end end }

local function sprite(surface) return { getProperties = function() return { get = function(_, name) return name == "Surface" and surface or nil end } end } end
local function device(parent) local d = { most = 500000, channel = 90000, power = 0, volume = 0, on = false, battery = false }
    function d:getParent() return parent end
    function d:getHasBattery() return self.battery end function d:setHasBattery(v) self.battery = v end
    function d:getPower() return self.power end function d:setPower(v) self.power = v end
    function d:getChannel() return self.channel end function d:setChannel(v) if v <= self.most then self.channel = v end end
    function d:getDeviceVolume() return self.volume end function d:setDeviceVolume(v) self.volume = v end
    function d:getMicIsMuted() return self.mic end function d:setMicIsMuted(v) self.mic = v end
    function d:getIsTurnedOn() return self.on end function d:setIsTurnedOn(v) self.on = v end return d end
local function radio() local r = { mod = {} } r.data = device(r)
    function r:getModData() return self.mod end function r:getDeviceData() return self.data end function r:setRenderYOffset(v) self.height = v end
    function r:getSprite() return sprite("99") end return r end
-- The game keeps a device inside its own range: 108 MHz for a table radio.
IsoRadio = { new = function(_, _, s) local r = radio() if s.name:find("appliances_radio", 1, true) then r.data.most = 108000 end return r end }
function getSprite(name) return { name = name, getProperties = function() return { has = function(_, p) return p == "IsSurfaceOffset" end, get = function(_, p) return p == "Surface" and "34" or nil end } end } end
local table1 = { getModData = function() return {} end, getSprite = function() return sprite("32") end }
local objects, room, loaded, asked = { table1 }, "security", false, nil
local spot = { getObjects = function() return { size = function() return #objects end, get = function(_, i) return objects[i + 1] end } end,
    getRoom = function() return { getName = function() return room end } end, AddSpecialObject = function(_, o) objects[#objects + 1] = o end }
function getCell() return { getGridSquare = function(_, x, y, z) asked = x .. "," .. y .. "," .. z return loaded and spot or nil end } end
local function pass(seconds) for _ = 1, seconds or 2 do clock = clock + 1000 M.pulse(clock) end end

-- The game's own functions, before ours answer for the one radio.
local stock = {}
local function plain(name, result, chance) return function() stock[name] = (stock[name] or 0) + 1 return result, chance end end
ISRadioAction = { performToggleOnOff = plain("toggle"), performSetChannel = plain("channel"), performMuteVolume = plain("mute"), performSetVolume = plain("volume"), performMuteMicrophone = plain("mic") }
ISDeviceBatteryAction = { invoke = plain("battery") }
ISMoveableSpriteProps = { canPickUpMoveable = plain("pick", true), canRotateMoveable = plain("rotate", true), canScrapObject = plain("scrap", { canScrap = true }, 40) }
M.install() M.install()

-- Any other save: no radio, no trace.
loaded = true pass() same(#objects, 1, "no radio without the story") same(world[B.KEY], nil, "no trace")
B.begin() loaded = false pass() same(#objects, 1, "the mall is far away") same(B.story().radio, nil, "nothing placed yet")
loaded, room = true, "toystore" pass() same(#objects, 1, "another map has no such room") room = "security"
pass() same(#objects, 2, "one radio") same(asked, "13895,5885,0", "on the table in the security room") pass(5) same(#objects, 2, "only one")
local one = objects[2] same(one.height, -2, "on the table, by the game's own sum")
local d = one.data same(d.on and d.battery and d.power, 1, "on, and full") same(d.channel, 146500, "on her channel") same(d.volume > 0, true, "it can be heard") same(d.mic, true, "a dead microphone")

-- The player tries everything.
local me = { setHaloNote = function(_, text) notes[#notes + 1] = text end }
local function act(mode, thing) ISRadioAction["perform" .. mode]({ device = thing, character = me }) end
act("ToggleOnOff", one) same(stock.toggle, nil, "the switch does nothing") same(notes[1], "It clicks. The light stays on.", "and says so")
same(saw, 0, "nobody else saw it") near = {} act("ToggleOnOff", one) same(saw, 1, "she saw it") near, notes[2] = nil, nil B.story().tried = 1
act("SetChannel", one) act("MuteVolume", one) act("SetVolume", one) act("MuteMicrophone", one) same(stock.mic, nil, "nor the microphone") same((stock.channel or 0) + (stock.mute or 0) + (stock.volume or 0), 0, "nor the dials") same(notes[2], "It turns. Nothing changes.", "the dial says so")
ISDeviceBatteryAction.invoke({ deviceData = d, character = me }) same(stock.battery, nil, "the battery stays in") same(B.story().tried, 6, "the tries are remembered")
same(ISMoveableSpriteProps.canPickUpMoveable({}, me, spot, one), false, "not picked up") same(ISMoveableSpriteProps.canRotateMoveable({}, spot, one), false, "not turned")
local scrap, chance = ISMoveableSpriteProps.canScrapObject({ object = one }, me) same(scrap.canScrap, false, "not taken apart") same(chance, 0, "the menu gets its number")
-- Something else switched it off or emptied it: on again within a second or two.
d.on, d.power, d.battery, d.channel, d.volume = false, 0, false, 88000, 0 pass() same(d.on and d.battery and d.power, 1, "on again") same(d.channel, 146500, "back on the channel") same(d.volume > 0, true, "loud enough again")

-- Every other radio is the game's own.
local other = radio() act("ToggleOnOff", other) act("SetChannel", other) act("MuteVolume", other) act("SetVolume", other) ISDeviceBatteryAction.invoke({ deviceData = other.data, character = me })
same(stock.toggle + stock.channel + stock.mute + stock.volume + stock.battery, 5, "once each") same(#notes, 6, "no more notes")
same(ISMoveableSpriteProps.canPickUpMoveable({}, me, spot, other), true, "others can be taken") same(ISMoveableSpriteProps.canPickUpMoveable({}, me, spot, nil), true, "and no object at all") same(ISMoveableSpriteProps.canRotateMoveable({}, spot, other), true, "turned")
scrap, chance = ISMoveableSpriteProps.canScrapObject({ object = other }, me) same(scrap.canScrap, true, "taken apart") same(chance, 40, "with the game's own chance")

-- After a load it is the same radio. Broken, it stays broken.
M.reset() B.reset() pass() same(#objects, 2, "no second one after a load")
objects[2] = nil pass(5) same(#objects, 1, "a broken radio is not replaced") same(B.story().radioGone, true, "and that is remembered") M.reset() B.reset() pass() same(#objects, 1, "after a load too")
print("BROADCAST_MALL_PASS checks=" .. checks)
