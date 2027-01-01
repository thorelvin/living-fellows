-- SPDX-License-Identifier: MIT
-- Example 1. All story state belongs to this add-on and this world.
-- The longest example: a story with its own start, house and people. Read The
-- Courier and The Turnoff first. They show the same ideas in less code.
-- How it works: the player picks the story before the game begins. accept()
-- starts it. After that, update() looks at the house every 1.5 seconds and
-- "story" remembers what has happened.
local API = require "LivingFellowsAPI"
if not API or not API.supports("1.0") then return end
local TITLE, OWNER = "Til Death Us Do Part", "example.tildeath"
local lf = assert(API.addon { id = OWNER, name = TITLE, version = "1.0.0", api = "1.0" })
-- This function came later than the first API. Ask for the function itself and
-- tell the player what is needed.
if not lf.places.trackZone then print(TITLE .. " needs Living Fellows 0.27.510 or later.") return end

-- One real house on the map. To move the story, change all of these and the
-- building and room further down.
local HOME = { x1 = 10744, y1 = 9407, x2 = 10753, y2 = 9416 }
local STOVE = { x = 10746, y = 9410, z = 0 }
local WEST = { x = 10744, y = 9413, z = 0 }
local SOUTH = { x = 10750, y = 9414, z = 0 }
local PORCH = { x = 10743, y = 9413, z = 0 }
local HALF_HOUR = 0.5
-- "story" is saved. The line below it is for this session only.
local story = assert(lf.save.data { started = false, attempts = 0 })
local ready, active, armed, watch, lastNote

-- Small helpers. Each gives nothing when the answer isn't known, and every
-- caller must be ready for that.
local function now()
    local clock = getGameTime and getGameTime()
    return clock and clock:getWorldAgeHours()
end

local function position()
    local p = getPlayer and getPlayer()
    if p and not p:isDead() then
        return { x = math.floor(p:getX()), y = math.floor(p:getY()), z = math.floor(p:getZ()) }
    end
end

local function square(p)
    if p and p.x and p.y and p.z then
        return { x = math.floor(p.x), y = math.floor(p.y), z = math.floor(p.z) }
    end
end

local function near(a, b, metres)
    return a and b and a.z == b.z and (a.x-b.x)^2 + (a.y-b.y)^2 <= metres^2
end

local function inBox(p)
    return p.x >= HOME.x1 and p.x <= HOME.x2 and p.y >= HOME.y1 and p.y <= HOME.y2
end

local function clearOutside(p)
    local t = lf.places.inspect(p)
    return t and t.loaded and t.outside and t.hasFloor and t.walkable
        and t.onFire == false and t.burntOut == false
end

-- Is the player carrying Kate or holding her up right now?
local function linked(rescue)
    return rescue and (rescue.state == "carry" or rescue.state == "help_walk")
end

-- The clock sees the player. This separate watch only records Kate's crossings.
local function arm()
    if armed or not active or story.loss or story.outcome then return end
    armed = lf.places.trackZone("home", HOME)
    if not armed then return end
    local area = { x1 = HOME.x1, y1 = HOME.y1, x2 = HOME.x2, y2 = HOME.y2, who = "companions" }
    watch = lf.places.watch(area, function(event)
        if event.id == story.kate then story.crossed = false end
    end, function(event)
        if event.id == story.kate then story.crossed = true end
    end)
end

-- Switch off the bedside radio once, after the house has passed inspection.
local function quietBedroom()
    local cell = getCell and getCell()
    local stand = cell and cell:getGridSquare(10744, 9411, 1)
    local room = stand and stand:getRoom()
    local site = room and cell:getGridSquare(10748, 9414, 1)
    if not site or site:getRoom() ~= room then return end
    local objects = stand:getObjects()
    for i = 0, objects:size() - 1 do
        local object = objects:get(i)
        if instanceof(object, "IsoRadio") then
            local data = object:getDeviceData()
            if data and not data:getIsTelevision() and data:getIsTurnedOn() then
                data:setIsTurnedOn(false)
                return
            end
        end
    end
end

-- The player's choice. Runs once, when the story begins.
local function accept()
    if story.started then return end
    story.started, story.since = true, now()
    active = true
    arm()
    story.timer = lf.timers.start("visitor", HALF_HOUR) == true
    quietBedroom()
end

-- The story start: its name in the list, the place, the clothes and who is
-- there. Living Fellows brings everyone in and reports with scenario.started.
assert(lf.scenarios.define {
    name = "home", label = TITLE,
    description = "You play Bob Smith. Your wife Kate Smith broke her leg. Someone is trying the door.",
    site = {
        label = "Upstairs in north Muldraugh", building = "10744:9407:10754:9417",
        room = "bedroom", at = { x = 10748, y = 9414, z = 1 },
        approach = { x = 10748, y = 9436, z = 0 },
    },
    outfit = {
        player = "Bob Smith's denim shirt, black trousers and black shoes. Choose Bald Spot at character creation.",
        partner = "Kate Smith wears a white blouse, navy trousers and black shoes",
        clothes = { "Base.Shirt_Denim", "Base.Trousers_Black", "Base.Shoes_Black" },
    },
    people = { {
        -- Kate starts in bed with a broken right leg.
        key = "kate", fracture = "right", relationship = "family",
        bed = { x = 10746, y = 9412, z = 1 },
        identity = { forename = "Kate", surname = "Smith", gender = "female" },
        appearance = {
            hair = "CentrePartingLong", hairColor = { 212/255, 171/255, 69/255 },
            clothes = { "Base.Shirt_FormalWhite_ShortSleeve", "Base.Trousers_NavyBlue", "Base.Shoes_Black" },
        },
    } },
    run = accept,
})

-- Check real treatment. An interrupted attempt or a handover cannot count.
local function care(kate)
    local c = kate.care
    if not c or c.part ~= "LowerLeg_R" then return end
    if c.lastSplint and c.lastSplint.state == "completed" and c.splinted then story.splint = true end
    if c.splinted == false then story.splint = nil end
    if c.lastMeal and c.lastMeal.hungerRelief > 0 then story.ate = true end
end

-- One word for what the kitchen is like now, or nothing when it can't be seen.
local function kitchen()
    local tile = lf.places.inspect(STOVE)
    if not tile or not tile.loaded or tile.room ~= "kitchen" then return end
    if tile.onFire or tile.burntOut then return "fire" end
    local oven = lf.places.stove(STOVE)
    if not oven or not oven.loaded or not oven.present then return end
    if oven.foods then
        for _, food in ipairs(oven.foods) do
            if food.burnt then return "burnt" end
        end
    end
    if oven.active and oven.powered then return "hot" end
    if oven.active == false then return "off" end
end

-- Say it once for each change, and only when the player stands close.
local function observeKitchen(player)
    if not near(player, STOVE, 3) then return end
    local changed = kitchen()
    if not changed or changed == story.kitchen then return end
    story.kitchen = changed
    if changed == "fire" then
        lf.player.think("The kitchen! I need a clear way out.")
    elseif changed == "burnt" then
        lf.player.think("Something burned. Check the oven before I go.")
    elseif changed == "hot" then
        lf.player.think("I can hear the oven cycling. Best stay close.")
    end
end

-- Keep the last trip for a return line. A shared exit is never abandonment.
local function checkHome(zone, player, patient, rescue)
    if not zone or not zone.known or not patient then
        story.alone, story.longTrip = nil, nil
        return
    end
    if zone.totalOutsideHours >= HALF_HOUR then story.totalReached = true end
    if linked(rescue) then
        story.alone, story.longTrip = nil, nil
        if not zone.inside and not inBox(patient) then story.carriedOut = true end
    elseif not zone.inside then
        if not inBox(patient) then
            story.alone, story.longTrip = nil, nil
            if story.carriedOut and story.crossed and rescue and near(player, patient, 3)
                and player.z == 0 and clearOutside(patient) and clearOutside(player) then
                story.rescued = true
            end
        else
            local tile = lf.places.inspect(patient)
            if tile and tile.loaded and tile.hasBuilding and tile.outside == false and rescue then
                story.alone = true
                if zone.outsideHours >= HALF_HOUR then story.longTrip = true end
            else
                story.alone, story.longTrip = nil, nil
            end
        end
    else
        local trip = zone.lastOutsideHours
        if story.alone and trip and inBox(patient) and rescue then
            if trip >= HALF_HOUR then story.returnLine = "long"
            elseif story.totalReached and not story.totalTold then story.returnLine = "many" end
        end
        story.alone, story.longTrip, story.carriedOut, story.tapped = nil, nil, nil, nil
    end
end

-- A visitor must walk to a real exterior square. The porch is outside the
-- west door. An unseen arrival is never a licence to demand goods indoors.
local function refuseRecruitment() return false end
assert(lf.people.setCanRecruit("bobby", refuseRecruitment))

-- The first ending wins. Everything else can call this safely.
local function finish(result, reason)
    if story.outcome then return end
    story.outcome, story.reason = result, reason
end

-- Ask how the demand went. Needed after a load, when nobody tells us.
local function readDemand()
    local outcome, reason = lf.people.standoffStatus(story.demand)
    if outcome and outcome ~= "pending" then finish(outcome, reason) end
end

-- "open", "closed", or nothing when the door isn't loaded.
local function door(point, side)
    local d = lf.places.door(point, side)
    if not d or not d.loaded or not d.present then return end
    if d.barricaded or d.locked or d.open == false then return "closed" end
    if d.open and d.barricaded == false and d.passageBlocked == false then return "open" end
end

-- Can the player see that square?
local function visible(p)
    local cell = getCell and getCell()
    local spot = cell and cell:getGridSquare(p.x, p.y, p.z)
    return spot and spot:isCanSee(getPlayer():getPlayerNum()) == true
end

-- Three tries to bring Bobby to the porch, and only when it is free and the
-- player is close enough to notice.
local function arrive(hour, player)
    if story.attempts >= 3 then finish("passed") return end
    if not near(player, PORCH, 18) or hour < (story.retryAt or 0) or not clearOutside(PORCH) then return end
    local tile = lf.places.inspect(PORCH)
    if tile.occupied ~= false then return end
    story.retryAt, story.attempts = hour + 0.1, story.attempts + 1
    story.request = lf.people.spawn {
        identity = { forename = "Bobby", surname = "Collins", gender = "male" },
        how = "walk_in", at = PORCH, key = "bobby", recruited = false,
        stayGameHours = 2, canRecruit = refuseRecruitment, weapon = { type = "Base.Hammer" },
    }
end

-- On the way back the player can use the signal. Recheck on click, since
-- the menu can outlive the visit or the door. A voice never crosses the map.
local function canTap()
    if not active or not story.signal or not story.alone or story.tapped or story.outcome then return false end
    local player = position()
    if not near(player, PORCH, 1) or player.x >= WEST.x then return false end
    local zone = lf.places.zoneStatus("home")
    local d = lf.places.door(WEST, "west")
    if not zone or not zone.known or zone.inside or not d or not d.loaded or not d.present then return false end
    if lf.people.find("kate") ~= story.kate or not story.kate then return false end
    local p = square(lf.people.get(story.kate))
    if not p or not inBox(p) or p.z < 0 or p.z > 1 then return false end
    local tile = lf.places.inspect(p)
    local help = lf.people.rescueStatus(story.kate)
    return help and tile and tile.loaded and tile.hasBuilding and tile.outside == false
        and near({ x=p.x, y=p.y, z=0 }, PORCH, 7) and not linked(help)
end

local function tap()
    if canTap() and lf.player.think("Tap, tap.") then
        story.tapped = true
        story.recognized = lf.people.say(story.kate, "I know that knock. Come on in.") == true
    end
end

-- The game first asks if the menu would have anything in it. Answer that, and
-- add nothing yet.
local function doorstep(index, menu, objects, test)
    if index ~= 0 or not canTap() then return end
    if test then return ISWorldObjectContextMenu.setTest() end
    menu:addOption("Tap twice for Kate", nil, tap)
end
if Events and Events.OnFillWorldObjectContextMenu then
    Events.OnFillWorldObjectContextMenu.Add(doorstep)
end

-- The visit, one step at a time: wait for the hour, bring him in, let him
-- knock, let him speak, then make the demand. Each step checks the one before.
local function visitor(hour, player, patient, rescue)
    if story.outcome then return end
    if story.demand then readDemand() return end
    if story.rescued or story.loss then
        finish(story.loss or "together")
        return
    end
    if not story.due then return end
    -- Two hours without a visit: let it go.
    if hour >= story.due + 2 then finish("passed") return end
    if not patient or not rescue then return end
    if linked(rescue) or player.z ~= 0 or not inBox(patient) then return end
    local bobby, fate = lf.people.find("bobby")
    if not bobby then
        if fate == "died" or fate == "left" then finish("passed", fate) return end
        if story.request then
            local state, reason = lf.people.spawnStatus(story.request)
            if state == "failed" and reason ~= "spawn_not_found" and reason ~= "api_unavailable" then
                story.request = nil
            end
        else
            arrive(hour, player)
        end
        return
    end
    local man = lf.people.get(bobby)
    local at = square(man)
    if not at or man.recruited or man.alive == false or not near(at, PORCH, 3) then return end
    if not clearOutside(at) then return end
    story.bobby = bobby
    local west, south = door(WEST, "west"), door(SOUTH, "south")
    -- He knocks once. What the player and Kate notice depends on where they are.
    if not story.knock then
        story.knock = hour
        if near(player, PORCH, 7) then
            story.noticed = true
            lf.player.think(story.signal and "Three knocks at the side door. Our signal is two."
                or "Three knocks at the side door. Someone wants in.")
        end
        if inBox(patient) and patient.z <= 1 and near({x = patient.x, y = patient.y, z = 0}, PORCH, 7) then
            story.heard = true
        end
    end
    local outside = clearOutside(player)
    if not outside and west ~= "open" then
        local inside = lf.places.inspect(player)
        if inside and inside.loaded and inside.hasBuilding and inside.outside == false and inBox(player)
            and west == "closed" and south == "closed" and hour - story.knock >= 0.25 then
            finish("held")
        end
        return
    end
    -- They must stand face to face before he speaks.
    if not near(player, at, 5) or not visible(at) or hour < (story.nextAsk or 0) then return end
    -- Outside, meet on the same side of the house. Inside, stand by the open west doorway.
    if outside and player.x >= WEST.x or not outside and not near(player, WEST, 2) then return end
    -- Words first. The demand comes a game minute later.
    if not story.warning then
        story.nextAsk = hour + 1/60
        if lf.people.say(bobby, "My boy cut his hand. One clean bandage. Don't make me use this hammer.") then
            story.warning = true
        end
        return
    end
    story.nextAsk = hour + 0.05
    -- Living Fellows runs the demand: pay, refuse, flee or fight.
    story.demand = lf.people.standoff({ bobby }, {
        take = { { type = "Base.Bandage", count = 1 } }, seconds = 40, after = "leave",
    })
end

-- One notebook line for each ending.
local endings = {
    paid = "I gave him a clean bandage. He said it was for his boy.",
    refused = "I refused. Find cover and check on Kate.",
    fought = "It came to a fight. Check on Kate as soon as I can.",
    fled = "I broke contact. I still need to check on Kate.",
    interrupted = "The demand is over. I need to look around.",
    together = "We got outside together. Check the leg before we go any farther.",
    held = "We kept the doors shut. Check the yard before going out.",
    passed = "The house is quiet for now. We can choose our own time to leave.",
}
-- Writes the notebook from the saved story, and only when the text changed.
local function notebook()
    local text
    if story.loss == "died" then text = "Kate died. I keep waiting to hear those two taps."
    elseif story.loss == "left" then text = "Kate and I went our separate ways."
    elseif story.loss then text = "Kate couldn't get into the bedroom. I'll have to go on alone."
    elseif story.outcome then text = endings[story.outcome]
    elseif story.demand or story.warning then text = "He wants a bandage. I can pay, refuse or get out of sight."
    elseif story.knock and story.noticed then text = "Someone's at the west door. Keep both doors shut or meet him outside."
    elseif story.splint then text = "Kate had a splint fitted. Walk with help on level ground. Carry her down the stairs."
    else text = "Kate broke her leg. Talk to her. Check the leg, find a splint or carry her outside." end
    if text == lastNote then return end
    local entry = lf.quests.get("home")
    if entry and entry.state ~= "open" then lastNote = text return end
    if lf.quests.set("home", { title = TITLE, giver = "Kate Smith", text = text,
        at = WEST, place = "Our house in north Muldraugh", quiet = lastNote == nil and story.noted == true }) then
        if story.outcome and not lf.quests.finish("home", story.loss and "failed" or "done") then return end
        lastNote, story.noted = text, true
    end
end

-- Kate can answer from her own experience. Keep a return until the player
-- actually opens the conversation. Closing a window never agrees a signal.
local function line(kate)
    if story.returnLine == "long" then
        return story.signal and "Half an hour. I tried the two taps on the headboard. Did you hear?"
            or "Been half an hour at least. Come here. Let me see your hands."
    elseif story.returnLine == "many" then
        return "All those little trips add up. Sit with me a minute?"
    elseif story.heard and not story.told then
        return story.signal and "Three knocks. I knew it wasn't you. I kept quiet."
            or "I heard three knocks downstairs. I didn't answer."
    elseif story.recognized then
        return "For a second I could smell that coffee. Two taps and I was back at our table."
    elseif story.rescued then
        return "You can let your arms shake now. We're out."
    elseif story.ate then
        return "That helped. Your turn. When did you last eat?"
    elseif kate.care and kate.care.bleeding then
        return "It's coming through. Pass me something clean to press on it."
    elseif story.signal then
        return "Two taps when you come back. Use the west door so I can hear you."
    end
    return "You shut the door, didn't you? I heard the handle turn while you were up here."
end

-- What she says about her leg depends on how it really is.
local function leg(kate)
    if kate.injury and kate.injury.mobility == "assisted" then
        return "That splint holds. Lend me your shoulder here. You'll have to carry me downstairs."
    elseif kate.injury then
        if kate.care and kate.care.bandaged and not kate.care.bleeding then
            return "The dressing's holding. I still can't put weight on it. I need a splint."
        end
        return "A board and something to tie it with. Or carry me. Clear the way first."
    elseif kate.care and kate.care.fractured == false then
        return "That leg's doing better. Let's see how far I get."
    end
    return "Take a look at it first. Tell me what you see."
end

-- Every choice asks this first, so no other companion gets Kate's lines.
local function ourPartner(id)
    return active and not story.loss and story.kate == id and lf.people.find("kate") == id
end

local function agree(id)
    if not ourPartner(id) then return false end
    story.signal = true
    return true
end

-- {greeting} and {leg} are filled in when the conversation opens.
assert(lf.dialogue.define {
    name = "coffee", start = "bedside",
    nodes = {
        bedside = {
            text = "{greeting}",
            choices = {
                { label = "We need a signal.", next = "signal",
                    available = function() return not story.signal end },
                { label = "How's the leg?", next = "leg" },
                { label = "What happened at the door?", next = "door",
                    available = function() return story.heard == true end },
                { label = "I'll check downstairs.", next = "kitchen" },
                { label = "I'm staying right here.", next = "stay" },
                { label = "Give me a minute.", close = true },
            },
        },
        signal = {
            text = "Remember how I'd tap the kitchen table when the coffee was ready?",
            choices = {
                { label = "Twice. I'll do that at the door.", next = "agreed", run = agree },
                { label = "Better keep quiet for now.", close = true },
            },
        },
        agreed = {
            text = "Two taps at the west door, then. Bring my blue mug. Chip facing out.",
            choices = { { label = "So you don't cut your lip. I know.", close = true } },
        },
        leg = { text = "{leg}", choices = { { label = "Let me see.", close = true } } },
        door = {
            text = "I couldn't see a face. I kept still. Check the yard before we go.",
            choices = { { label = "Good thinking.", close = true } },
        },
        kitchen = {
            text = "Check the oven and both doors. If you find food, bring some up for us.",
            choices = { { label = "I'll be careful.", close = true } },
        },
        stay = {
            text = "Then put your back against mine. I'll watch the window. You take the stairs.",
            choices = { { label = "Just like our first night camping.", close = true } },
        },
    },
})

-- Opens the conversation, and then marks what has been said.
assert(lf.interactions.define {
    name = "bedside", label = "Check in with Kate", available = ourPartner,
    run = function(id)
        if not ourPartner(id) then return end
        local kate = lf.people.get(id)
        if not kate then return end
        local returned = story.returnLine
        local ok = lf.dialogue.open(id, "coffee", { values = { greeting = line(kate), leg = leg(kate) } })
        if not ok then return end
        story.talked = true
        if returned then
            if returned == "many" then story.totalTold = true end
            story.returnLine = nil
        elseif story.heard and not story.told then
            story.told, story.noticed = true, true
        elseif story.recognized then
            story.recognized = nil
        end
    end,
})

-- Both offers open a confirmation. The player's ordinary help actions
-- also work, including while the story is waiting for another decision.
local function canHelp(id)
    if not ourPartner(id) then return false end
    local s = lf.people.rescueStatus(id)
    return s ~= nil and not linked(s) and (s.canAssist or s.canCarry) == true
end
assert(lf.interactions.define {
    name = "leave_together", label = "Offer to help Kate leave", available = canHelp,
    run = function(id)
        if not canHelp(id) then return end
        local s = lf.people.rescueStatus(id)
        if s and s.canAssist then return lf.people.assist(id) end
        if s and s.canCarry then return lf.people.carry(id) end
    end,
})

-- Try the first line at arrival. A warning already on screen gets to finish.
-- At 1.5 seconds a check, twelve cooldowns cover even a 15-second line.
local function greet(id, hour, player, patient)
    if not ready or not active or story.greeted or story.talked or story.loss or story.outcome
        or (story.greets or 0) >= 3 or (story.cooldowns or 0) >= 12
        or not hour or not story.since or hour >= story.since + HALF_HOUR
        or not near(player, patient, 4) then return end
    local said, reason = lf.people.say(id, "Shut the door, honey. Are you hurt?")
    if not said and reason == "speech_cooldown" then
        story.cooldowns = (story.cooldowns or 0) + 1
    else
        story.greets = (story.greets or 0) + 1
        story.greeted = said == true
    end
end

-- Runs every 1.5 seconds. First it makes sure everyone is here, then it looks
-- at the house, the visitor and the notebook, in that order.
local function update()
    if not ready or not active then return end
    local hour, player = now(), position()
    if not hour or not player then return end
    local id, fate = lf.people.find("kate")
    if fate == "left" or fate == "died" then story.loss = fate end
    -- Kate is gone. Finish what was under way and stop.
    if story.loss then
        if story.demand and not story.outcome then readDemand() end
        if not story.demand then finish(story.loss) end
        notebook()
        if watch then lf.places.unwatch(watch) watch = nil end
        if armed and lf.places.stopZone("home") then armed = nil end
        if story.outcome then active = false end
        return
    end
    if not id or (story.kate and story.kate ~= id) then return end
    local kate = lf.people.get(id)
    if not kate or not kate.recruited then return end
    story.kate, story.since = id, story.since or hour
    local patient, rescue = square(kate), lf.people.rescueStatus(id)
    local zone = armed and lf.places.zoneStatus("home")
    if not story.outcome then
        checkHome(zone, player, patient, rescue)
        care(kate)
        observeKitchen(player)
    end
    if not linked(rescue) then greet(id, hour, player, patient) end
    -- Kate keeps the signal as a memory of her own. Four tries, then let it be.
    if story.signal and not story.remembered and (story.memoryTries or 0) < 4 then
        story.memoryTries = (story.memoryTries or 0) + 1
        story.remembered = lf.companions.remember(id, "Two taps meant the coffee was ready. Now they mean you're home.") == true
    end
    -- The timer may have run out while the game was loading. The clock decides.
    if not story.due and hour >= story.since + HALF_HOUR then
        local _, why = lf.timers.get("visitor")
        if not story.timer or why == "timer_not_found" then story.due = hour end
    end
    visitor(hour, player, patient, rescue)
    -- The story has ended, so the watches around the house can stop.
    if story.outcome then
        if watch then lf.places.unwatch(watch) watch = nil end
        if armed and lf.places.stopZone("home") then armed = nil end
    end
    -- Bobby came, but it never came to a demand. Ask him to go.
    if story.outcome and not story.demand and not story.sentAway and (story.request or story.bobby)
        and hour < (story.due or story.since) + 3 and hour >= (story.leaveAt or 0) then
        story.leaveAt = hour + 0.05
        local visitorId = lf.people.find("bobby")
        if visitorId then story.sentAway = lf.people.leave(visitorId) == true end
    end
    notebook()
end

-- Go on only if this world was started with this story.
assert(lf.events.on("game.ready", function()
    ready, watch, armed, lastNote = true, nil, nil, nil
    local name, answer = lf.scenarios.current()
    active = name == "home" and answer == "chosen" and story.started == true
    if active then arm() end
end))
-- Tells who really arrived. Never assume it: look at the outcome.
assert(lf.events.on("scenario.started", function(event)
    if event.name ~= "home" or not story.started then return end
    for _, row in ipairs(event.people) do
        if row.key == "kate" then
            if row.outcome == "spawned" and row.id and lf.people.find("kate") == row.id
                and (not story.kate or story.kate == row.id) then
                story.kate = row.id
                local kate = lf.people.get(row.id)
                if kate and kate.recruited and not linked(lf.people.rescueStatus(row.id)) then
                    greet(row.id, now(), position(), square(kate))
                end
            elseif row.outcome == "failed" then story.loss = "missing" end
        end
    end
end))
-- Half an hour has passed. From now on somebody may come to the door.
assert(lf.events.on("timer.finished", function(event)
    if active and event.name == "visitor" and not story.due then story.due = now() end
end))
assert(lf.tasks.every { name = "check_home", lane = "background", intervalMs = 1500, run = update })
