-- SPDX-License-Identifier: MIT
local SC = LivingFellows
local Aftermath = SC.OddballRoadsideAftermath
local count = 0
local function check(condition, reason)
    assert(condition, reason)
    count = count + 1
end

SC.GameplayUtil = {
    call = function(object, name, ...)
        if object and object[name] then return object[name](object, ...), true end
        return nil, false
    end,
    isDead = function(actor) return actor.dead == true end,
}

local function fixture(token)
    local door = { opened = false, locked = true }
    function door:setOpen(value) self.opened = value end
    function door:setLocked(value) self.locked = value end
    function door:isOpen() return self.opened end
    function door:isLocked() return self.locked end
    local car = { speed = 0, started = true, token = token, exits = 0 }
    function car:getCurrentSpeedKmHour() return self.speed end
    function car:isEngineStarted() return self.started end
    function car:shutOff() self.started = false end
    function car:getSeat(actor) return actor.vehicle == self and 0 or -1 end
    function car:getPassengerDoor() return { getDoor = function() return door end } end

    local actor = { vehicle = car, bumpDone = true }
    function actor:getVehicle() return self.vehicle end
    function actor:setKnockedDown(value) self.knocked = value end
    function actor:isKnockedDown() return self.knocked end
    function actor:setBumpDone(value) self.bumpDone = value end
    function actor:isBumpDone() return self.bumpDone end

    return { token = token }, actor, car, door
end

SC.Actor = { stop = function() return true end }
SC.Vehicle = { exit = function(actor, car, seat)
    check(seat == 0 and actor.vehicle == car, "Len must use his exact native driver seat")
    car.exits = car.exits + 1
    if car.blocked then return false end
    actor.vehicle = nil
    return true
end }

local fireAllowed, verifiedFire, seatTransfer = false, false, false
local ignitions, deaths = 0, 0
SCBridge = {
    roadsideFireAllowed = function() return fireAllowed end,
    igniteRoadsideWreck = function(car, token)
        if token ~= car.token or not fireAllowed or not verifiedFire then return false end
        ignitions, car.fire = ignitions + 1, token
        return true
    end,
    roadsideDeathDone = function(car, token) return car.body == token end,
    finishRoadsideFallDeath = function(actor, car, token)
        if not actor.bumpDone or token ~= car.token then return false end
        actor.dead, car.body, deaths = true, token, deaths + 1
        return true
    end,
    finishRoadsideSeatedDeath = function(actor, car, token)
        if not seatTransfer or actor.vehicle ~= car or car.fire ~= token then return false end
        actor.dead, car.body, deaths = true, token, deaths + 1
        return true
    end,
}

local function silent() return false end
local len, driver, wreck, door = fixture("Len")
local function pole(now) return Aftermath.update("pole", len, driver, wreck, now, silent) end
wreck.speed = 4
check(not pole(0) and len.aftermath == nil, "the fall did not begin while the wreck moved")
wreck.speed, wreck.blocked = 0, true
check(not pole(100) and not wreck.started and door.locked, "impact shut down the wreck")
check(not pole(2000) and not door.locked and door.opened, "started the driver-only exit")
check(not pole(3200) and door.locked and not door.opened and driver.vehicle == wreck,
    "blocked exit rolled the door and driver back")
wreck.blocked = false
check(not pole(3300) and not pole(4500) and len.aftermath == "standing"
    and driver.vehicle == nil, "verified exit before the standing beat")
check(not pole(5800) and len.aftermath == "falling" and not driver.bumpDone,
    "cleared stale fall completion and requested the native fall")
check(not pole(6000) and not driver.dead, "waited for the stock fall to finish")
local _, restored = fixture("Len")
restored.vehicle, driver = nil, restored
check(not pole(6100) and not driver.bumpDone and not driver.dead,
    "cold restore requested the unfinished fall on the new actor")
driver.bumpDone = true
check(pole(6500) and driver.dead and wreck.body == "Len",
    "confirmed Len's stock corpse after standing and falling")
check(pole(7000) and deaths == 1 and wreck.exits == 2, "Len's aftermath was idempotent")

local della, driver2, wreck2, door2 = fixture("Della")
local spoken = {}
local function fire(now)
    return Aftermath.update("fire", della, driver2, wreck2, now,
        function(beat) spoken[beat] = true return true end)
end
check(not Aftermath.fireAllowed(), "the no-fire sandbox prevents eligibility")
check(not fire(100) and not fire(2100) and not wreck2.fire,
    "a disabled sandbox did not produce an ignition receipt")
fireAllowed = true
check(Aftermath.fireAllowed() and not fire(2300) and della.aftermath == "impact",
    "an unverified ignition cannot start the burning outcome")
verifiedFire = true
check(not fire(2500) and della.aftermath == "burning" and ignitions == 1 and spoken.impact,
    "one verified ignition advances the exact wreck")
check(not fire(2800) and spoken.ignition and driver2.vehicle == wreck2,
    "Della speaks after ignition while still seated")
check(not fire(7600) and spoken.last and door2.locked and not door2.opened
    and not driver2.dead, "unverified seat transfer stays pending in the locked car")
seatTransfer = true
check(fire(8000) and driver2.dead and wreck2.body == "Della" and ignitions == 1,
    "one seated body ends the burning outcome")
local cold = { token = "Della", aftermath = "burning" }
check(Aftermath.update("fire", cold, nil, wreck2, 9000, silent)
    and cold.aftermath == "complete" and deaths == 2 and ignitions == 1,
    "cold reload confirms the durable corpse without a new driver or fire")
SC_TEST_REPORT = "ROADSIDE_AFTERMATH_PASS checks=" .. count
