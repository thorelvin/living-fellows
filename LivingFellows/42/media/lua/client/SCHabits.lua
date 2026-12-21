-- SPDX-License-Identifier: MIT

LivingFellows = LivingFellows or {}
local SC = LivingFellows
local Habits = {}
SC.Habits = Habits

local fights = setmetatable({}, { __mode = "k" })
local credited = setmetatable({}, { __mode = "k" })
local usedFights, lastLineAt = {}, -math.huge
local calmMs, ticketMs = 30000, 120000
local smokeLines = {
    camp = {
        common = {
            "I'll be on the back steps. Give me a minute.",
            "Chair's wet. I'm sitting anyway.",
            "Been carrying this one since Tuesday.",
            "Before all this, I used to come out here to get away from the television.",
            "Wind's coming around. Sit this side of me.",
        },
        practical = { "Put down 'sat on a bucket' in the duty book." },
        cautious = { "Gate's in sight from here. I can finish it." },
    },
    fight = {
        common = {
            "Give me a second. I'm still gripping the handle.",
            "I can still hear it. I know it's quiet.",
            "I was fine till somebody asked if I was fine.",
            "I can open my hand now. That's something.",
        },
        cautious = { "I'm gonna sit where I can see everybody." },
        caring = { "Tell me everybody made it. Then tell me again." },
        stressed = { "Could you strike it for me? My hands are still going." },
    },
    tobacco = {
        common = {
            "Blue pack. Had it before we crossed Dixie. Anybody pick it up?",
            "Anybody got a spare? I can pay you in zucchini.",
            "Half a pack by the sink. Anybody's?",
        },
    },
    igniter = {
        common = {
            "I got a cigarette. You got a match that's dry?",
            "I'll trade you this lighter for one that lights.",
            "That matchbox feels awful light.",
            "I used the last match on supper. Supper was worth it.",
        },
    },
    reply = {
        common = {
            "Mind if I sit with you while you smoke?",
            "Just stay a minute. I'll keep an eye on the gate.",
            "Wind's coming around. I'll sit on this side.",
        },
    },
    former = { common = { "I quit in February. You can still sit here." } },
    interrupted = {
        common = { "Already out. Hand me my gloves.", "I'll finish this some other time." },
    },
}

local function U() return SC.GameplayUtil end

local function recordFor(actor)
    local id = actor and U().idOf(actor)
    return id and SC.Registry and SC.Registry.byId(id) or nil
end

local emptyDowntime = {}
local function savedFor(record, readOnly)
    if not record or not record.state then return nil end
    local saved = record.state.downtime
    if type(saved) == "table" then return saved end
    if readOnly then return emptyDowntime end
    saved = {}
    record.state.downtime = saved
    return saved
end

local function gameHours()
    local clock = type(getGameTime) == "function" and getGameTime()
    local hours = clock and U().call(clock, "getWorldAgeHours")
    return tonumber(hours)
end

local function cooldownHour(value)
    return type(value) == "number" and value == value and value < math.huge and value > 0 and value or 0
end

local function roll(record, salt, size)
    return math.abs(U().stableHash(tostring(record.id) .. ":" .. salt)) % size
end

function Habits.smokingProfile(actor, readOnly)
    local record = recordFor(actor)
    if not record or not record.recruited then return nil end
    if CharacterTrait and CharacterTrait.SMOKER
        and U().call(actor, "hasTrait", CharacterTrait.SMOKER) == true then
        return "smoker"
    end
    local saved = savedFor(record, readOnly)
    if not saved then return nil end
    local profile = saved.smokingHabit
    if profile == nil then
        local choice = not record.restored and roll(record, "smoking-habit", 100)
        profile = choice == 0 and "social" or choice == 1 and "former" or "none"
        if not readOnly then saved.smokingHabit = profile end
    end
    if profile == "social" or profile == "former" then return profile end
end

function Habits.noteKill(actor, zombie, now)
    if not actor or not zombie or credited[zombie] or not Habits.smokingProfile(actor) then return end
    credited[zombie] = true
    local fight = fights[actor]
    if not fight or fight.readyAt then
        local x, y, z = U().position(actor)
        fight = { kills = 0, health = U().nativeHealth(actor), startedAt = now,
            scope = SC.BaseLife and SC.BaseLife.isInside(actor) and "camp" or "field",
            x = x, y = y, z = z }
        fights[actor] = fight
    end
    fight.kills = fight.kills + 1
    fight.lastDangerAt = now
end

local function freshSenses(snapshot, now)
    local sight = snapshot and tonumber(snapshot.time)
    local reflex = snapshot and tonumber(snapshot.reflexTime)
    local observed = sight and math.max(sight, reflex or sight)
    return observed and observed <= now and now - sight <= 2500 and now - observed <= 1000
end

local function calm(snapshot)
    return (snapshot.threatCount or 0) == 0 and (snapshot.immediateCount or 0) == 0
        and (snapshot.pressure or 0) <= 0 and not snapshot.humanThreat
        and (not snapshot.player or (snapshot.player.danger or 0) == 0)
end

local function freshCalm(snapshot, now)
    return freshSenses(snapshot, now) and calm(snapshot)
end

function Habits.observe(actor, snapshot, now)
    local fight = fights[actor]
    if not fight then return end
    if fight.readyAt then
        if now - fight.readyAt > ticketMs then fights[actor] = nil end
        return
    end
    if not freshSenses(snapshot, now) then return end
    local health = U().nativeHealth(actor)
    if (fight.health and health and fight.health - health >= 25)
        or (snapshot.immediateCount or 0) >= 3 then
        fight.closeCall = true
    end
    if not calm(snapshot) then
        fight.lastDangerAt = now
        return
    end
    if now - fight.lastDangerAt < calmMs then return end
    if fight.kills >= 4 or fight.closeCall and fight.kills >= 1 then
        fight.readyAt = now
    else
        fights[actor] = nil
    end
end

local function eligible(actor, commands)
    return commands and commands.recruited and not commands.temporaryStay
        and not commands.expeditionMember and not commands.expeditionMoving
        and (not SC.Expedition or not SC.Expedition.isMember
            or not SC.Expedition.isMember(actor))
        and (not SC.BaseWatch or not SC.BaseWatch.isLeader or not SC.BaseWatch.isLeader(actor))
        and U().call(actor, "getVehicle") == nil
end

local function availableFight(actor, now)
    local fight = fights[actor]
    if not fight or not fight.readyAt or fight.used or now - fight.readyAt > ticketMs then return nil end
    local previous = usedFights[fight.scope]
    if previous and fight.startedAt <= previous.lastDangerAt + calmMs
        and previous.startedAt <= fight.lastDangerAt + calmMs
        and fight.z == previous.z
        and (not fight.x or not previous.x or
            (fight.x - previous.x)^2 + (fight.y - previous.y)^2 <= 144) then return nil end
    return fight
end

function Habits.canPauseInField(actor, snapshot, now)
    return availableFight(actor, now) ~= nil and freshCalm(snapshot, now) == true
end

local function say(actor, beat, now, lines, subject)
    if not SC.Dialogue or now - lastLineAt < 18000 then return false end
    local previous = SC.Dialogue.lastSpokenAt and SC.Dialogue.lastSpokenAt(actor)
    if previous and now - previous < 20000 then return false end
    local record = recordFor(actor)
    if not record or roll(record, beat .. ":" .. tostring(math.floor(now / 1000)), 4) ~= 0 then
        return false
    end
    if SC.Dialogue.say(actor, "habit." .. (subject or "smoke") .. "." .. beat, (lines or smokeLines)[beat]) then
        lastLineAt = now
        return true
    end
    return false
end

local function smokeCompany(actor, now, snapshot)
    for _, ally in ipairs(snapshot and snapshot.allies or {}) do
        local peer = ally.actor
        if peer and peer ~= actor and U().distance(actor, peer) <= 3 then
            local commands = SC.Commands and SC.Commands.peek(peer)
            local busy = SC.ActionSupervisor and SC.ActionSupervisor.current(peer)
            if not busy and commands and commands.order ~= "guard" and eligible(peer, commands) then
                say(peer, Habits.smokingProfile(peer) == "former" and "former" or "reply", now)
                return
            end
        end
    end
end

local function smokingCandidate(actor, commands, snapshot, now, readOnly)
    local saved = savedFor(recordFor(actor), readOnly)
    local profile = saved and Habits.smokingProfile(actor, readOnly)
    if not profile or not freshCalm(snapshot, now) or not eligible(actor, commands)
        or U().characterStatValue(actor, "FATIGUE", 0) >= 0.70 then return nil end
    local hour = gameHours()
    if not hour or hour < cooldownHour(saved.nextSmokeHour) then return nil end
    local base = SC.BaseLife
    local camp = base and base.isInside(actor) == true
    local fight = availableFight(actor, now)
    if not camp and (not fight or commands.order ~= "follow"
        or not base or not base.isOutdoorSquare(actor)) then return nil end
    if commands.order ~= "base_duty" and commands.order ~= "stay" and commands.order ~= "follow" then return nil end

    local craving = profile == "smoker" and SC.Vitals.nicotineWithdrawal(actor) or 0
    local record = recordFor(actor)
    local period = math.floor(hour / 4)
    if profile == "former" and (not fight or roll(record, "former:" .. period, 4) ~= 0) then return nil end
    local quietBreak = roll(record, "break:" .. period, profile == "social" and 9 or 4) == 0
    if not fight and not quietBreak and (craving or 0) < 0.20 then return nil end
    return { kind = "smoke_break", score = fight and 64 or (craving or 0) >= 0.20 and 58 or 35,
        camp = camp, fight = fight, deadlines = { approaching = 25000, animating = 35000 },
        fact = { activity = "smoke_break", afterFight = fight ~= nil } }
end

local drinkCaps = { Beer = 0.25, Cider = 0.25, Wine = 0.10, Whiskey = 0.03 }
local drinkTypes = {
    "BeerCan", "BeerBottle", "BeerImported", "Cider", "Wine", "Wine2",
    "WineOpen", "Wine2Open", "WineAged", "WineScrewtop", "Whiskey",
}
local drinkStockTypes = {}
for _, itemType in ipairs(drinkTypes) do drinkStockTypes["Base." .. itemType] = true end

local drinkLines = {
    evening = {
        common = {
            "Two cups. We can wash 'em in the morning.",
            "They sold this as a local beer. Reckon it's very local now.",
            "A little bourbon after supper. Bottle's in the flour tin.",
            "That one's for when the radio comes back.",
        },
        caring = { "I poured you a short one. You were there too." },
        stressed = { "Used to drink this watching the ball game. I still reach for the volume when the room gets quiet." },
    },
    shortage = {
        common = {
            "I know which cupboard it's in. I was asking who moved it.",
            "Put the bottle up. I keep finding reasons to walk past it.",
            "I told myself after supper. Then I ate supper at four.",
        },
    },
    recovery = {
        common = {
            "Coffee for me. I'm staying with coffee.",
            "Leave my cup where it is. I just wanted to sit with y'all.",
            "Can you walk down to the gate with me? I need something to do with my feet.",
        },
    },
}

function Habits.drinkingProfile(actor, readOnly)
    local record = recordFor(actor)
    if not record or not record.recruited then return nil end
    local saved = savedFor(record, readOnly)
    if not saved then return nil end
    local profile = saved.drinkingHabit
    if profile == nil then
        local choice = not record.restored and roll(record, "drinking-habit", 100)
        profile = (choice == 0 or choice == 1) and "occasional"
            or choice == 2 and "dependent" or choice == 3 and "recovery" or "none"
        if not readOnly then saved.drinkingHabit = profile end
    end
    return profile ~= "none" and profile or nil
end

function Habits.isImpairedDriver(actor)
    local record = recordFor(actor)
    return record ~= nil and record.recruited
        and U().characterStatValue(actor, "INTOXICATION", 0) >= 10 or false
end

local function beverageCap(actor, item, storage)
    if not drinkStockTypes[U().itemType(item)] then return nil end
    if storage and storage.category ~= "general" and storage.category ~= "food"
        and storage.category ~= "fresh_food" then return nil end
    local opened, fluidType = SC.NativeHabitActions.canOpenHabitDrink(actor, item, storage ~= nil)
    return opened and drinkCaps[fluidType] or nil
end

local function drinkCandidate(actor, commands, snapshot, now, readOnly)
    local profile = Habits.drinkingProfile(actor, readOnly)
    if profile ~= "occasional" and profile ~= "dependent" then return nil end
    if not freshCalm(snapshot, now) or not eligible(actor, commands)
        or (commands.order ~= "base_duty" and commands.order ~= "stay")
        or not SC.BaseLife.isInside(actor) or Habits.isImpairedDriver(actor)
        or U().characterStatValue(actor, "FATIGUE", 0) >= 0.70 then return nil end
    local saved = savedFor(recordFor(actor), readOnly)
    local hour = gameHours()
    if not hour or hour < cooldownHour(saved.nextDrinkHour) then return nil end
    if profile == "occasional" then
        local time = getGameTime()
        local localHour = U().call(time, "getTimeOfDay")
        if not localHour or localHour < 18 or localHour >= 23 then return nil end
    end
    return { kind = "drink_break", score = profile == "dependent" and 55 or 40,
        camp = true, profile = profile, deadlines = { animating = 35000 },
        fact = { activity = "drink_break" } }
end

function Habits.candidate(actor, commands, snapshot, now, desiredKind, readOnly)
    if desiredKind == "smoke_break" then return smokingCandidate(actor, commands, snapshot, now, readOnly) end
    if desiredKind == "drink_break" then return drinkCandidate(actor, commands, snapshot, now, readOnly) end
    local smoke = smokingCandidate(actor, commands, snapshot, now, readOnly)
    local drink = drinkCandidate(actor, commands, snapshot, now, readOnly)
    if drink and (not smoke or drink.score > smoke.score) then return drink end
    return smoke
end

function Habits.handles(activity)
    return activity and (activity.kind == "smoke_break" or activity.kind == "drink_break")
end

local function smokeSquare(actor, activity)
    local base = SC.BaseLife
    local current = U().squareOf(actor)
    if base.isOutdoorSquare(current) and (not activity.camp or not base.isInside(actor, "parking")) then
        return current
    end
    if not activity.camp then return nil end
    local x, y, z = U().position(actor)
    if not x then return nil end
    for radius = 1, 2 do
        for dx = -radius, radius do
            for dy = -radius, radius do
                if math.max(math.abs(dx), math.abs(dy)) == radius then
                    local square = U().gridSquare(x + dx, y + dy, z)
                    if square and base.isInside(square) and not base.isInside(square, "parking")
                        and base.isOutdoorSquare(square) and U().isSquareFree(square) then return square end
                end
            end
        end
    end
end

local function settle(actor, activity, status, now, snapshot)
    local saved, hour = savedFor(recordFor(actor)), gameHours()
    if not saved or not hour or not status then return end
    if status.lit and not activity.lit then
        activity.lit = true
        saved.nextSmokeHour = hour + 0.5
        if snapshot and say(actor, activity.fight and "fight" or "camp", now) then
            activity.spoken = true
        end
    end
    if status.consumed and not activity.consumed then
        activity.consumed = true
        saved.nextSmokeHour = hour + 4
        if snapshot and not activity.spoken then smokeCompany(actor, now, snapshot) end
    end
end

local function miss(actor, kind, now)
    local saved, hour = savedFor(recordFor(actor)), gameHours()
    if saved and hour then saved.nextSmokeHour = hour + 1 end
    if kind then say(actor, kind, now) end
end

local function withdraw(actor, activity, kind)
    local logistics, work = SC.Logistics, SC.BaseWork
    if not activity.camp or activity.supplyTrip and not activity.supply then return false, "no_habit_supply" end
    if not activity.supply then
        local supply, cursor, status = logistics.findHabitSupply(actor, kind, activity.cursor, activity.supplyPredicate)
        activity.cursor = cursor
        if status == "searching" then return nil, "looking_for_smoking_supplies" end
        if not supply then return false, "no_habit_supply" end
        activity.supply, activity.supplyTrip, activity.transfer = supply, true, {}
    end
    local supply = activity.supply
    local accepted, reason = work.withdrawFromStorage(actor, activity.transfer,
        supply.storage, supply.container, supply.item, {
            noApproach = true,
            validate = function() return logistics.validateHabitSupply(actor, supply, activity.supplyPredicate) end,
        })
    if not accepted then return false, reason end
    if reason ~= "base_supply_taken" then return nil, reason end
    activity.supply, activity.transfer = nil, nil
    return true
end

local function drinkVoice(actor, beat, now, snapshot)
    if say(actor, beat, now, drinkLines, "drink") then return end
    if beat ~= "evening" then return end
    for _, ally in ipairs(snapshot and snapshot.allies or {}) do
        local peer = ally.actor
        if peer and peer ~= actor and U().distance(actor, peer) <= 3
            and Habits.drinkingProfile(peer) == "recovery"
            and not (SC.ActionSupervisor and SC.ActionSupervisor.current(peer))
            and eligible(peer, SC.Commands.peek(peer)) then
            say(peer, "recovery", now, drinkLines, "drink")
            return
        end
    end
end

local function settleDrink(actor, activity, status, now, snapshot)
    local volume = status and tonumber(status.consumedLiters)
    if not volume or volume <= 0 or activity.consumed then return end
    local saved, hour = savedFor(recordFor(actor)), gameHours()
    if saved and hour then
        activity.consumed = true
        saved.nextDrinkHour = hour + (activity.profile == "dependent" and 8 or 24)
        if snapshot then drinkVoice(actor, "evening", now, snapshot) end
    end
end

local function pollDrink(actor, activity, snapshot, now)
    local native, logistics = SC.NativeHabitActions, SC.Logistics
    if activity.nativeHabitStarted then
        local status = native.habitDrinkStatus(actor)
        settleDrink(actor, activity, status, now, snapshot)
        if status and status.active then return nil, activity.kind end
        if activity.consumed then return true, "serving_consumed" end
        return false, status and status.reason or "drinking_interrupted"
    end

    activity.supplyPredicate = activity.supplyPredicate or function(item, source)
        return beverageCap(actor, item, source) ~= nil
    end
    local item = logistics.habitCarriedSupply(actor, drinkTypes, activity.supplyPredicate)
    if not item then
        local taken, reason = withdraw(actor, activity, "beverage")
        if taken == nil then return nil, reason end
        if taken then item = logistics.habitCarriedSupply(actor, drinkTypes, activity.supplyPredicate) end
    end
    if not item then
        local saved, hour = savedFor(recordFor(actor)), gameHours()
        if saved and hour then saved.nextDrinkHour = hour + 1 end
        if activity.profile == "dependent" then drinkVoice(actor, "shortage", now, snapshot) end
        return false, "no_potable_beverage"
    end
    local cap = beverageCap(actor, item)
    local accepted, reason
    if cap then accepted, reason = native.startHabitDrink(actor, item, cap) end
    if not accepted then
        local saved, hour = savedFor(recordFor(actor)), gameHours()
        if saved and hour then saved.nextDrinkHour = hour + 1 end
        return false, reason or "beverage_changed"
    end
    activity.nativeHabitStarted = true
    return nil, activity.kind
end

-- A single visit owns search, optional transfer, local approach and the native
-- action. It is advanced by the normal Downtime cadence and lease.
function Habits.poll(actor, activity, commands, snapshot, now)
    if not eligible(actor, commands) or not freshCalm(snapshot, now) then return false, "unsafe_break" end
    if activity.kind == "drink_break" then
        if not SC.BaseLife.isInside(actor) then return false, "left_camp" end
        return pollDrink(actor, activity, snapshot, now)
    end
    local native, logistics = SC.NativeHabitActions, SC.Logistics
    if activity.nativeHabitStarted then
        local status = native.smokeStatus(actor)
        settle(actor, activity, status, now, snapshot)
        if status and status.active then return nil, "smoke_break" end
        if activity.consumed then return true, "cigarette_consumed" end
        return false, status and status.reason or "smoking_interrupted"
    end
    if not activity.item then
        local tobacco, igniter = logistics.smokingSupplies(actor)
        if not tobacco or not igniter then
            local kind = not igniter and "igniter" or "tobacco"
            local taken, reason = withdraw(actor, activity, kind)
            if taken == nil then return nil, reason end
            if taken then tobacco, igniter = logistics.smokingSupplies(actor) end
            if not tobacco or not igniter then
                miss(actor, not igniter and "igniter" or "tobacco", now)
                return false, reason or "smoking_supplies_missing"
            end
        end
        activity.item, activity.material = tobacco, igniter
    end
    activity.square = activity.square or smokeSquare(actor, activity)
    if not activity.square then
        miss(actor, nil, now)
        return false, "no_safe_smoking_spot"
    end
    if U().squareOf(actor) ~= activity.square then
        if not activity.camp then return false, "field_break_position_changed" end
        local ok, reason = SC.Navigation.request(actor, activity.square, "walk", {
            action = "smoke_break", requireSameSquare = true, supervisorToken = activity.supervisorToken,
        })
        activity.approaching = ok == true
        if not ok then miss(actor, nil, now) end
        if ok then return nil, reason end
        return false, reason
    end
    activity.approaching = false
    if activity.fight and not availableFight(actor, now) then
        return false, "post_fight_break_already_taken"
    end
    local accepted, reason = native.startSmoke(actor, activity.item, activity.material)
    if not accepted then
        miss(actor, nil, now)
        return false, reason
    end
    activity.nativeHabitStarted = true
    if activity.fight then
        activity.fight.used = true
        usedFights[activity.fight.scope] = activity.fight
    end
    return nil, "smoke_break"
end

function Habits.cancel(actor, activity, reason)
    if activity.transfer and SC.BaseWork.cancelHabitWithdrawal then
        local stopped, why = SC.BaseWork.cancelHabitWithdrawal(actor, activity.transfer, reason)
        if stopped == false then return false, why end
        activity.transfer = nil
    end
    if activity.nativeHabitStarted and activity.kind == "drink_break" then
        local stopped, why, receipt = SC.NativeHabitActions.cancelHabitDrink(actor, reason)
        settleDrink(actor, activity, receipt or SC.NativeHabitActions.habitDrinkStatus(actor), U().nowMs())
        return stopped, why
    end
    if activity.nativeHabitStarted then
        local stopped, why, receipt = SC.NativeHabitActions.cancelSmoke(actor, reason)
        settle(actor, activity, receipt or SC.NativeHabitActions.smokeStatus(actor), U().nowMs())
        if stopped == false then return false, why end
        if activity.lit and not activity.consumed and reason ~= "unsafe_break" then
            say(actor, "interrupted", U().nowMs())
        end
    end
    return true
end

function Habits.reset()
    fights = setmetatable({}, { __mode = "k" })
    credited = setmetatable({}, { __mode = "k" })
    usedFights, lastLineAt = {}, -math.huge
end

SC.provideRole("drivingFitness", "Habits")

return Habits
