-- SPDX-License-Identifier: MIT

if type(require) == "function" then
    require "SCCustody"
    require "SCCustodyWorkChecks"
    pcall(require, "SCBaseLife")
    pcall(require, "SCWorkTransport")
    pcall(require, "SCDialogue")
    pcall(require, "SCNativeList")
end

LivingFellows = LivingFellows or {}
local SC = LivingFellows
SC.Production = SC.Production or {}
local Production = SC.Production
local Custody = SC.Custody
local Checks = SC.CustodyWorkChecks

-- Base production runs finite, player-visible orders (fell trees, saw planks,
-- dig graves, bury the dead) on top of the ordinary base job queue. Every
-- world, inventory, XP and wear effect comes from the real vanilla timed
-- action queued through SCNativeActions; this module only chooses targets,
-- supplies tools, proves post-conditions and keeps bounded runtime state.
Production.VERSION = 1
Production.CARGO_MARKER = "LF_ProductionOrderId"
Production.SAW_RECEIPT = "LF_ProductionSawReceipt"

local PRODUCTION_WORK_KINDS = {
    chop_tree = true, saw_logs = true, dig_grave = true, bury_body = true, fill_grave = true,
    grab_body = true, drop_body = true, throw_body_window = true, burn_body = true,
}
-- Written on a body before it is grabbed; the grapple respawns the body as a
-- new object but carries its modData, so the tag finds it after the drop.
Production.HAUL_TAG = "LF_CorpseHaul"
Production.BURNED_TAG = "LF_CorpseBurned"
Production.FALLEN_NAME = "LF_FallenName"
Production.FALLEN_DISPLAY_NAME = "LF_FallenDisplayName"
-- Collect/burn helpers live in one table so the module keeps its local count
-- and each function's upvalues well inside Kahlua's limits.
local Disposal = { urgentAt = {} }
-- Shovels with DIG_PLOW are sorted into Farming supplies, but the same
-- physical shovel carries DIG_GRAVE. Earthwork must search that shelf too.
local TOOL_CATEGORIES = { "tools", "farming", "construction", "crafting", "general", "weapons" }
local SPEECH = {
    ["work.fell.start"] = { chance = 35, actorMs = 45000 },
    ["work.fell.timber"] = { chance = 60, actorMs = 20000 },
    ["work.fell.tired"] = { chance = 50, actorMs = 120000 },
    ["work.tool.broken"] = { chance = 100, actorMs = 0 },
    ["work.saw.done"] = { chance = 25, actorMs = 60000 },
    ["burial.dig.start"] = { chance = 30, actorMs = 60000 },
    ["burial.dig.done"] = { chance = 40, actorMs = 60000 },
    ["burial.lower"] = { chance = 35, actorMs = 30000 },
    ["burial.haul.start"] = { chance = 35, actorMs = 60000 },
    ["burial.haul.drag"] = { chance = 20, actorMs = 45000 },
    ["burial.haul.drop"] = { chance = 25, actorMs = 30000 },
    ["burial.haul.tally"] = { chance = 100, actorMs = 30000 },
    -- Spoken exactly when danger forces the drop, so it ignores the usual
    -- silence-near-threats rule (still bounded by its actor cooldown).
    ["burial.haul.threat"] = { chance = 100, actorMs = 20000, urgent = true },
    ["burn.ignite"] = { chance = 60, actorMs = 30000 },
    ["burn.watch"] = { chance = 15, actorMs = 60000 },
    ["burn.rain"] = { chance = 50, actorMs = 60000 },
    ["burn.fire_spread"] = { chance = 100, actorMs = 20000, urgent = true },
}
local GALLOWS_CHANCE = { caring = 20, cautious = 35, practical = 50, brave = 50 }

local descriptors = {}
local descriptorOrder = {}
local actorStates = setmetatable({}, { __mode = "k" })
local storageItemCursors = setmetatable({}, { __mode = "k" })
local scans = {}
local claims = {}
local quotaReservations = {}
local burialOutcomes = {}
local burialOutcomeOrder = {}
local phases = {}
local ceremonies = {}
local ceremonyOrder = {}
local blockLog, blockLogSize = {}, 0
local pendingAmen = nil
local lastProductionSpeechAt = -math.huge
local chopSession = { native = false, fallback = false }
local metrics = {
    treesFelled = 0, planksMade = 0, gravesDug = 0, bodiesBuried = 0, gravesClosed = 0,
    bodiesDragged = 0, bodiesBurned = 0, fallenBuried = 0,
    emulatedChopHits = 0, candidateFailures = 0, blocked = 0, errors = 0, lastError = nil,
}

local function U()
    return SC.GameplayUtil
end

local function now()
    return U().nowMs()
end

local function invoke(object, name, ...)
    return U().call(object, name, ...)
end

local function validNumber(value)
    if type(value) ~= "number" or value ~= value then return nil end
    return value
end

local function storageItemSlice(container)
    local items, readable = U().call(container, "getItems")
    if not readable then items = type(container) == "table" and container.items or nil end
    local size = U().listSize(items)
    if size == 0 then return {} end
    local budget = math.max(1, math.floor((validNumber(U().config("campStorageItemBudget"))
        or SC.Config.defaults.campStorageItemBudget)))
    local count = math.min(size, budget)
    local start = (storageItemCursors[container] or 0) % size
    local result = {}
    for offset = 0, count - 1 do
        local item = U().listGet(items, (start + offset) % size)
        if item ~= nil then result[#result + 1] = item end
    end
    storageItemCursors[container] = (start + count) % size
    return result
end

local function sourceItemAvailable(storage, itemType)
    if SC.BaseLife.storageReserve(storage, itemType) == 0 then return true end
    return SC.BaseLife.availableCountExact(storage, itemType) > 0
end

local function actorId(actor)
    return U().idOf(actor)
end

local function natives()
    return SC.NativeActions
end

-- The native facade rejects ordinary dispatch while a human pacing pause, a
-- visual pose or another owned activity is in progress. Those are waits, not
-- failures: they must never cool down or exhaust a work target.
local TRANSIENT_PREFIXES = {
    "action_pacing", "visual_action_active", "visual_effect_pending",
    "actor_state_busy", "activity_", "diagonal_corner",
}

local function transientRejection(reason)
    reason = tostring(reason or "")
    for _, prefix in ipairs(TRANSIENT_PREFIXES) do
        if string.sub(reason, 1, #prefix) == prefix then return true end
    end
    return false
end

local function actorPacing(actor)
    local native = natives()
    if native and type(native.pacingStatus) == "function" then
        local ok, pacing = pcall(native.pacingStatus, actor)
        return ok and pacing == true
    end
    return false
end

local function pointKey(x, y, z)
    return tostring(x) .. ":" .. tostring(y) .. ":" .. tostring(z or 0)
end

local function stableHash(text)
    local utility = U()
    if utility and type(utility.stableHash) == "function" then
        return math.abs(tonumber(utility.stableHash(text)) or 0)
    end
    return #tostring(text) * 7919
end

-- ---------------------------------------------------------------------------
-- Dialogue: short prayers mixed with bleak, public-service gallows humor.
-- Lines stay ASCII so Kahlua and every font render them unchanged.
-- ---------------------------------------------------------------------------

local POOLS = {
    ["work.fell.start"] = {
        common = {
            "Stand clear. This one's coming down.",
            "Axe, tree, sweat. In that order.",
            "Trees don't bite. Best thing I can say about anything out here.",
            "Honest work. Loud work. Keep an eye on the treeline.",
            "If anything shambles out of the woods, yell before I do.",
        },
        brave = { "Let them hear it. Let them come.",
            "Hundred-year oak against one stubborn survivor. My money's on me." },
        cautious = { "Every swing rings the dinner bell. Keep watch.",
            "I stop the second something moves. Promise." },
        caring = { "Sorry, old tree. We need walls more than shade now.",
            "Stay back a bit. I don't want to catch anyone on the backswing." },
        practical = { "Planks don't grow on trees. Well. They do. Slowly.",
            "Working from the camp side out. Shorter hauls." },
        steady = { "Tree first. Back pain later.",
            "Starting on the timber. Weather's holding. Small mercies." },
    },
    ["work.fell.timber"] = {
        common = {
            "Timber!", "Timber! ...Old habits.", "Down she goes.",
            "That's walls, firewood and a bad back. Mostly the back.",
            "Tree's down. The birds can file a complaint.",
        },
        brave = { "Timber! Next!", "Tell the forest it's losing." },
        cautious = { "Down. Loud, though. Let's see who heard that.",
            "Timber. Now we wait and listen." },
        caring = { "There. Rest now, big fella.", "Nobody under it. Good." },
        practical = { "Logs on the ground. Fetch them before the rain does.",
            "One tree. Adding it to the ledger." },
        stressed = { "Timber! God, that was loud." },
        low = { "Stood a hundred years. Gone in an afternoon. Sounds familiar." },
        steady = { "Down it goes. More or less where intended.",
            "Tree's down. Nothing else fell with it. Good enough." },
    },
    ["work.fell.tired"] = {
        common = {
            "Arms are jelly. Give me a minute.",
            "I need to breathe or I'll swing wide.",
            "The tree's winning on stamina.",
            "Give me ten breaths. Then the tree gets the rest.",
            "Grip's gone soft. Pausing before the axe follows.",
            "Tree can wait. My shoulders filed a complaint.",
        },
        caring = { "Taking a breather. Don't worry about me." },
        practical = { "Resting before I hurt myself. Efficient, not lazy." },
        steady = { "Brief pause. My arms have submitted a formal request.",
            "Still upright. Resting before that changes." },
    },
    -- %1 is the bare noun of the speaker's own tool ("hand axe"), so every
    -- line names it as a specific one: "the" or "this", never "a".
    ["work.tool.broken"] = {
        common = {
            "The %1's done. Died doing what it loved.",
            "That's the end of this %1. Anyone got a spare?",
            "Broke the %1. Put it on my tab.",
            "The %1 gave out. Better it than my wrist.",
            "This %1 won't finish another stroke. Finding a spare.",
            "The %1 snapped. Someone mark it for scrap.",
        },
        practical = { "The %1 failed. I need a replacement from storage." },
        steady = { "The %1's finished. It chose an inconvenient time.",
            "The %1 broke. Nothing dramatic, apart from stopping the work." },
    },
    ["work.saw.done"] = {
        common = {
            "Planks. Stack them where the rats can't nest.",
            "Three planks from one log. The math still works.",
            "Sawdust in my teeth. Worth it.",
            "There's your wall. Some assembly required.",
        },
        brave = { "Keep them coming. I'll saw the whole county." },
        cautious = { "Stacked and stored. Nothing lying around to trip on." },
        caring = { "These'll keep someone warm or safe. Maybe both." },
        practical = { "Logs converted. Construction stock updated." },
        steady = { "Planks are done. Almost worth the sawdust.",
            "More boards for the pile. The system limps onward." },
    },
    ["burial.dig.start"] = {
        common = {
            "Six feet. Or as close as this clay allows.",
            "Digging. Somebody has to.",
            "Shovel's heavier than it looks today.",
            "Every town needs a graveyard. Ours is just newer.",
            "Dig, sweat, repeat.",
            "Ground's soft today. Small favors.",
            "Shovels out. Same as yesterday.",
        },
        brave = {
            "Deep enough that they don't walk out of this one.",
        },
        cautious = {
            "Deep enough that nothing digs its way back. That's the standard.",
        },
        caring = {
            "They deserve better than the roadside. This is better.",
        },
        practical = {
            "Natural soil, good drainage. It'll do.",
        },
        low = {
            "I used to dig flower beds.",
        },
        stressed = {
            "Just dig. Don't think. Dig.",
        },
    },
    ["burial.dig.done"] = {
        common = {
            "Grave's ready. Wish it wasn't.",
            "Room for five. No reservations needed.",
            "Done. Nobody tell me how many more we need.",
            "Six feet and one last favor. Grave's ready.",
            "Fresh earth, clean edges. I wish that mattered more.",
            "Shovel down. We can bring them over now.",
            "Deep enough. That's a miserable thing to be pleased about.",
            "Grave's ready. I'll wash the shovel after.",
        },
        practical = {
            "Grave complete. Five places.",
        },
        brave = {
            "Done. Bring me the next one.",
        },
        caring = {
            "It's ready. As good a spot as any.",
        },
        low = {
            "Another hole. The county's turning into one big one.",
        },
    },
    ["burial.lower"] = {
        common = {
            "Easy. Down you go.",
            "No more walking for you, friend.",
            "You're off shift now.",
            "Lie still. That's all we ask.",
            "Whoever you were, you're done carrying it.",
            "Easy does it. No rush now.",
            "Down you go. Sleep tight.",
        },
        brave = {
            "Stay down this time. That's an order.",
        },
        cautious = {
            "Checked twice. It's not getting up.",
        },
        caring = {
            "Somebody loved you once. Go easy.",
        },
        practical = {
            "Interred. Next.",
        },
        stressed = {
            "Don't look at the face. Don't look at the face.",
        },
        low = {
            "Sometimes I think they're the lucky ones. Then I remember the smell.",
        },
        hopeful = {
            "Go on. Someone's waiting for you.",
        },
    },
    ["burial.prayer"] = {
        common = {
            "Lord, take this one home. And lock the door behind them.",
            "May the ground hold you better than the world did.",
            "We give you back to the earth. Please let the earth keep you.",
            "Rest now. Whatever you were carrying, you can put it down.",
            "Heaven, one more coming up. Please don't send them back.",
            "Amen. Please stay down. Also, amen.",
        },
        brave = { "Go on ahead. Save us a seat, not a fight.",
            "You fought. You fell. Now you rest. We'll handle the fighting." },
        cautious = { "Lord, keep them sleeping. We'll keep the shovels handy.",
            "Rest in peace. Mostly rest." },
        caring = { "Whoever you were waiting for, I hope they found you first.",
            "Sleep now. You're not alone out here anymore." },
        practical = { "Short prayer, long day. Amen.",
            "Grave filled, soil packed. Lord, the rest is yours." },
        stressed = { "Please stay down. I can't do this twice." },
        low = { "Somebody's kid. Somebody's everything. Now just somebody under the dirt." },
        hopeful = { "One day there'll be headstones, names and flowers. One day.",
            "Rest. The rest of us are still trying." },
    },
    ["burial.gallows"] = {
        common = {
            "Ashes to ashes, dust to dust. Kentucky keeps the rest.",
            "Rest easy. The world ended. You just caught up.",
            "Here lies somebody. That's more than most get now.",
            "Remember, folks: a buried neighbor is a neighbor who stays put.",
            "Please remain calm and horizontal.",
            "Good news, friend. No more taxes, no more bills, no more walking.",
            "This burial brought to you by the good people still breathing.",
        },
        brave = { "Civil defense says six feet. We gave you six feet and a speech." },
        cautious = { "Stay put, stay quiet, stay dead. Three simple rules." },
        caring = { "I'd bring flowers, but the florist is one of them now." },
        practical = { "Another resident with permanent housing." },
        stressed = { "Amen. Amen. Okay. Walking away now." },
        low = { "The end of the world has terrible funeral arrangements." },
    },
    ["burial.amen"] = {
        common = {
            "Amen.",
            "...Amen.",
            "Amen. Stay down.",
            "What they said.",
            "Rest easy.",
            "Amen. Back to work.",
            "Amen. And stay there.",
            "Amen. Somebody keep watch while we put the tools away.",
        },
        practical = {
            "Amen. Shovels back in storage.",
        },
        caring = {
            "Amen. Rest well.",
        },
    },
    ["burial.ritual.rubber_duck_oracle"] = { common = {
        "By yellow wing and squeaking beak, keep this one down and quiet.",
        "The Duck has reviewed the deceased. Approved for rest.",
        "The Duck says the water runs deep. Sleep where it cannot reach you.",
        "One small squeak for a life larger than this grave.",
    } },
    ["burial.ritual.bourbon_blessing"] = { common = {
        "Here's to you. I'd pour one out, but Kentucky's rationing.",
        "To your name, even if we never learned it. Kentucky will remember.",
        "May the last good bourbon wait wherever you went.",
        "Barrel's empty, but the blessing isn't. Rest easy, friend.",
    } },
    ["burial.ritual.spiffo_salute"] = { common = {
        "*salutes* Colonel Spiffo, another customer has left the building.",
        "Colonel Spiffo, stand at ease. This one has earned a quiet shift.",
        "One final salute. No uniforms left, but we can still show respect.",
        "Spiffo would keep the lights on for you. We remember who you were.",
    } },
    ["burial.ritual.gnome_commander"] = { common = {
        "Gnome Command, one more soldier reporting below ground.",
        "Gnome Command, assign this soul a garden with no graves to dig.",
        "Little sentries, keep watch. This one has done enough standing guard.",
        "Mission complete. We will carry your name back to camp.",
    } },
    ["burial.ritual.sports_pep_talk"] = { common = {
        "Final whistle, champ. You played the whole game.",
        "Take a seat, teammate. The rest of us can play the next quarter.",
        "Coach says you gave everything. For once, I agree with coach.",
        "No scoreboard tonight. Just a person worth remembering.",
    } },
    ["burial.ritual.mannequin_apology"] = { common = {
        "Sorry. You were real, weren't you? I'm so sorry.",
        "I should have known you were more than a shape in the dark.",
        "Sorry I mistook silence for safety. We will not forget your face.",
        "No one should end up looking like a store display. Rest now.",
    } },
    ["burial.haul.start"] = {
        common = {
            "Grab the ankles. Lift with the legs. Theirs, not yours.",
            "Come on, friend. One last walk. Well, drag.",
            "Room's ready for you. Let's go.",
            "Up you come. Nobody gets left in the yard.",
            "Another one for the pile. Lift.",
            "Up we go. You're lighter than the last one.",
            "Sorry about this. It's nothing personal.",
        },
        brave = {
            "On three. One... two... never mind, I've got you.",
            "Come on, big fella. Your carriage awaits.",
        },
        cautious = {
            "Checking twice. Still dead. Okay, moving.",
        },
        caring = {
            "Easy now. I've got you. You're going somewhere quiet.",
            "Gently. They were somebody's.",
        },
        practical = {
            "Body secured. Moving.",
            "Taking this one. Clear the path.",
        },
        stressed = {
            "Don't look at me. Don't look at me.",
        },
        low = {
            "I've carried more dead this month than groceries in my life.",
        },
    },
    ["burial.haul.drag"] = {
        common = {
            "Heavier than they look. They always are.",
            "You could help, you know. No? Figures.",
            "Nearly there. Don't wake up.",
            "Mind the bumps. Not that you'd complain.",
            "One foot. Other foot. Repeat until dead.",
            "Stiff as a bench. Heavy as two.",
            "Every one of them weighs a ton.",
        },
        practical = {
            "Keep it steady. Almost there.",
        },
        stressed = {
            "Just keep walking. Just keep walking.",
        },
        low = {
            "Everybody gets dragged somewhere in the end.",
        },
        brave = {
            "Keep up, pal.",
        },
        cautious = {
            "Slow. Watch the doorway.",
        },
        caring = {
            "Almost there. Sorry for the bumps.",
        },
    },
    ["burial.haul.drop"] = {
        common = {
            "Your stop.",
            "Wait here. Not like you're going anywhere.",
            "And... down.",
            "End of the road. Rest where I leave you.",
            "Here we are. Sorry about the ride.",
            "Set down gently. That still matters.",
            "There. With your friends.",
            "Last stop. Everybody off.",
            "Pile's getting tall.",
        },
        practical = {
            "Placed. Next.",
        },
        brave = {
            "Next!",
        },
        caring = {
            "Rest here a while.",
        },
        low = {
            "Another one on the pile. Another name nobody'll say.",
        },
    },
    ["burial.haul.threat"] = {
        common = {
            "Dropping the body! Contact!",
            "Sorry, pal. Hold that thought.",
            "Body down. Eyes up. We've got company.",
            "Sorry, friend. I need both hands now.",
            "Leave them here. Deal with the moving threat.",
            "Contact ahead! Put the body down and move.",
            "Putting you down. Stay put while I deal with your friend!",
        },
        brave = {
            "Put it down! We've got live ones!",
        },
        cautious = {
            "Contact! Leaving the body!",
        },
        caring = {
            "Sorry, friend. I'll come back for you!",
        },
        practical = {
            "Dropping it. Weapon up.",
        },
        stressed = {
            { "Shit! Live one!", clean = "Crap! Live one!" },
        },
        low = {
            "Even the dead get interrupted.",
        },
    },
    ["burn.ignite"] = {
        common = {
            "Burn, baby, burn!",
            "Disco inferno!",
            "Light 'em up.",
            "Ashes to ashes. We'll skip the dust.",
            "Warmest you've been in weeks, friend.",
            "Cremation. Cheaper than a plot, and no digging.",
            "Stand back. Here it goes.",
            "Fire's cleaner than the ground.",
        },
        brave = {
            "Let it burn. Nothing gets up from ash.",
            "Burn hot, burn fast.",
        },
        cautious = {
            "Stand back. Watch the grass!",
        },
        caring = {
            "Go up easy. Nothing down here can hurt you now.",
            "Sorry it has to be this way.",
        },
        practical = {
            "Fuel poured. Lighter lit. Stand clear.",
        },
        stressed = {
            "Don't breathe it in. Don't breathe it in.",
        },
        low = {
            "Used to be barbecues on Sundays.",
        },
        hopeful = {
            "Up with the smoke, friend. Somewhere better.",
        },
    },
    ["burn.watch"] = {
        common = {
            "Nobody poke it.",
            "Keep an eye on the embers.",
            "Smells like... no. Not finishing that sentence.",
            "Embers still live. Keep the water close.",
            "Waiting for ash. Nobody steps through yet.",
            "Pyre's holding. Wind's the part I don't trust.",
            "Keep the buckets handy.",
            "Don't stand downwind. Trust me.",
            "Watching the fire. Not watching what's in it.",
        },
        practical = {
            "Watching the burn. Nothing moves.",
        },
        cautious = {
            "Wind's shifting. Watch the grass.",
        },
        caring = {
            "I'll stay till it's done. Somebody should.",
        },
    },
    ["burn.prayer"] = {
        common = {
            "From dust you came. We sped things up. Amen.",
            "Lord, take the smoke. It's all that's left of them.",
            "Let the fire keep what the world couldn't.",
            "Rise with the smoke. Stay up there this time.",
            "Go up with the smoke. Don't come back down.",
            "Lord, these are yours. Take the ashes too.",
            "Burn clean. Rest clean.",
        },
        caring = {
            "Nothing left to hurt you now. Go on home.",
        },
        cautious = {
            "Burned clean. Nothing comes back from that. Amen.",
        },
        brave = {
            "Sorry, friend. Fire's the only sure thing.",
        },
        practical = {
            "Short prayer. Hot fire. Amen.",
        },
    },
    ["burn.gallows"] = {
        common = {
            "Well done. And I mean that literally.",
            "Another satisfied customer of the Knox County Crematorium.",
            "*hums* Burn, baby, burn... disco inferno. ...Sorry. Someone had to.",
            "Smokey says only you can prevent forest fires. Smokey isn't here.",
            "Nobody gets up from that. Nobody.",
            "Smells like a cookout. A bad one.",
            "Fire department's closed. Pyre department's open.",
            "Smoke signals. Hope nobody's reading.",
        },
        practical = {
            "Burn complete. Ash doesn't bite.",
        },
        stressed = {
            "Okay. It's out. It's out. We're fine.",
        },
        brave = {
            { "Burn, you ugly bastards.", clean = "Burn, you ugly things." },
        },
    },
    ["burn.fire_spread"] = {
        common = {
            "Fire's spreading! Get back!",
            "That's not the pyre anymore! Move!",
            "That's grass burning. Clear the line now!",
            "Fire crossed the stones. Back away from it!",
            "Move the fuel! The flame is travelling.",
            "Forget the pyre. Save the house.",
            "Grass is catching! Stamp it out!",
            "Fire's loose! Buckets!",
        },
        stressed = {
            "It's spreading! It's spreading!",
        },
    },
    ["burn.rain"] = {
        common = {
            "Rain's got the fire. We'll try again later.",
            "Too wet to burn. Figures.",
            "Water won. We wait for dry timber.",
            "Smoke without heat. Rain has the last word.",
            "Too soaked to catch. Cover the fuel and wait.",
            "Sky called it off. Nobody light another match.",
            "Wet wood, wet bodies. This'll take all day.",
            "Sky picked a poor time to start helping.",
        },
        practical = {
            "Rain's killing the fire. More fuel.",
        },
        stressed = {
            "Come on, burn. Burn!",
        },
        low = {
            "Even the sky wants them to stay.",
        },
    },
    -- A fallen companion's own grave. %1 is the name; never gallows humor.
    ["burial.fallen"] = {
        common = {
            "Rest easy, %1. You watched our backs. We've got it from here.",
            "%1. We'll remember. Every one of us.",
            "Sleep, %1. The road's quiet now.",
            "%1. You were one of us. You still are.",
            "Goodbye, %1. Thanks for every watch you stood.",
            "We kept you as long as we could, %1.",
            "Rest, %1. We'll take the next watch.",
        },
        caring = {
            "Goodbye, %1. You were one of us. You always will be.",
            "I'm sorry, %1. I'm so sorry.",
        },
        brave = {
            "%1 fought to the end. Nobody forgets that.",
            "You went down fighting, %1. We'll finish it.",
        },
        cautious = {
            "Sleep sound, %1. We'll keep the gate shut.",
        },
        practical = {
            "%1 kept this place running. We'll keep it running.",
        },
        low = {
            "First the world. Now %1. Rest, friend.",
        },
    },
    ["burial.haul.tally"] = {
        common = {
            "That's %1 today. Kentucky's generous.",
            "Number %1. I've stopped looking at faces.",
            "Today's count: %1. Not a record. Yet.",
            "I've hauled %1 today. My back's keeping its own count.",
            "%1 today. The shovel's getting more exercise than the stove.",
            "That makes %1. I wish I was counting anything else.",
            "%1 so far. Somebody else can keep the count tomorrow.",
            "Today's total is %1. No, there isn't a prize.",
        },
        brave = {
            "That's %1. Keep them coming.",
        },
        low = {
            "That's %1 today. Every one of them had a mother.",
        },
    },
    ["burial.haul.uniform"] = {
        common = {
            "Uniform. They were on duty when it happened.",
            "One of the people who came to help. Easy with this one.",
            "Badge, boots, the works. Somebody's hero.",
            "They wore that to keep us safe. Gently.",
            "Uniform still buttoned. They tried to keep things decent.",
            "Used to call people like this when we needed help.",
            "I'll carry them carefully. Seems like the least we owe.",
            "Don't recognize the face. Recognize the work clothes.",
        },
        practical = {
            "Uniform. Check the pockets for keys and a radio first.",
        },
    },
    ["burial.haul.dressed"] = {
        common = {
            "Dressed up for something. Never got there.",
            "Good clothes. Somebody had plans.",
            "Sorry about the outfit. Mud doesn't come out.",
            "Ready for a party that never started.",
            "Somebody ironed that shirt. That's what gets me.",
            "Special occasion, I guess. Nobody plans their last outfit.",
            "Those shoes weren't made for this much walking.",
            "I'll try not to tear the good clothes any worse.",
        },
    },
    ["burn.night"] = {
        common = {
            "Fire at night. Every dead thing for a mile will see it.",
            "Bright as a beacon. Let's make it quick.",
            "Warmest light we've had in weeks. Wrong reason.",
            "Keep an eye beyond the fire. That's where the trouble will be.",
            "Light travels farther than I'd like tonight.",
            "Night's cold. This isn't how I wanted to warm up.",
            "Can see the smoke against the stars. Wish I couldn't.",
            "Fire's bright enough. Don't bring out another lamp.",
        },
        cautious = {
            "Night fire. Somebody watch the dark, not the flames.",
        },
    },
    ["burial.dig.rain"] = {
        common = {
            "Digging in the rain. The hole fills as fast as I empty it.",
            "Mud, mud and more mud. Perfect.",
            { "Rain in the grave. Hell of a day for it.", clean = "Rain in the grave. What a day for it." },
            "Rainwater in my collar, grave water in my boots.",
            "At least the shovel goes in easy. Coming out is another matter.",
            "Ground's drinking faster than I am.",
            "I've dug worse ground. I've had better weather.",
            "Nothing says a proper funeral like mud up to your knees.",
        },
        practical = {
            "Wet ground digs easy. Small blessing.",
        },
    },
}

local function registerDialogue()
    if not SC.Dialogue or type(SC.Dialogue.register) ~= "function" then return false end
    for topic, pool in pairs(POOLS) do SC.Dialogue.register(topic, pool) end
    return true
end

local function commandState(actor)
    if SC.Commands and type(SC.Commands.peek) == "function" then
        local ok, state = pcall(SC.Commands.peek, actor)
        if ok and type(state) == "table" then return state end
    end
    return {}
end

local function threatNearby(actor, runtime)
    local state = type(runtime) == "table" and runtime
        or (U().peekActorState and U().peekActorState(actor)) or nil
    local snapshot = type(state) == "table" and state.snapshot or nil
    if type(snapshot) ~= "table" or type(snapshot.threats) ~= "table" then return false end
    local radius = (validNumber(U().config("productionLoudThreatRadius")) or SC.Config.defaults.productionLoudThreatRadius)
    local limitSq = radius * radius
    for index = 1, math.min(#snapshot.threats, 32) do
        local threat = snapshot.threats[index]
        if type(threat) == "table" and (tonumber(threat.distanceSq) or math.huge) <= limitSq then
            return true
        end
    end
    return false
end

-- Outdoor production starts no new work at night. Missing game
-- time (headless tests, early boot) never invents a night.
local function lumberNight()
    if type(getGameTime) ~= "function" then return false end
    local ok, gameTime = pcall(getGameTime)
    if not ok or gameTime == nil then return false end
    local value, called = invoke(gameTime, "getTimeOfDay")
    local hour = called and tonumber(value) or nil
    if hour == nil then return false end
    hour = hour % 24
    local startHour = (validNumber(U().config("productionLumberNightStartHour"))
        or SC.Config.defaults.productionLumberNightStartHour)
    local endHour = (validNumber(U().config("productionLumberNightEndHour")) or SC.Config.defaults.productionLumberNightEndHour)
    if startHour > endHour then return hour >= startHour or hour < endHour end
    return hour >= startHour and hour < endHour
end

-- Occasional lines only: chance, per-actor and party cooldowns, and never
-- while a threat is visible. Speech never gates or delays work state.
local function speak(actor, topic, arguments, salt, runtime, ordinaryTopic)
    ordinaryTopic = ordinaryTopic or topic
    local spec = SPEECH[topic] or SPEECH[ordinaryTopic]
    if not spec or not SC.Dialogue or type(SC.Dialogue.say) ~= "function" then return false end
    if spec.urgent ~= true and threatNearby(actor, runtime) then return false end
    local current = now()
    if spec.urgent ~= true
        and current - lastProductionSpeechAt < (validNumber(U().config("productionSpeechGroupCooldownMs"))
            or SC.Config.defaults.productionSpeechGroupCooldownMs) then
        return false
    end
    -- An urgent line is bounded by its own per-actor cooldown, not by
    -- whatever the companion happened to say a moment before the danger.
    local urgentKey = spec.urgent == true and (tostring(actorId(actor)) .. ":" .. topic) or nil
    if urgentKey then
        if current - (Disposal.urgentAt[urgentKey] or -math.huge) < spec.actorMs then return false end
    elseif spec.actorMs > 0 and type(SC.Dialogue.lastSpokenAt) == "function"
        and current - (tonumber(SC.Dialogue.lastSpokenAt(actor)) or -math.huge) < spec.actorMs then
        return false
    end
    local key = tostring(actorId(actor)) .. ":" .. ordinaryTopic .. ":" .. tostring(salt or current)
    if stableHash(key) % 100 >= spec.chance then return false end
    if topic ~= ordinaryTopic and (not SC.Dialogue.has or not SC.Dialogue.has(topic)) then topic = ordinaryTopic end
    local spoken = SC.Dialogue.say(actor, topic, nil, arguments, { recentLimit = 4, salt = key })
    if spoken == true then
        lastProductionSpeechAt = current
        if urgentKey then Disposal.urgentAt[urgentKey] = current end
    end
    return spoken == true
end

function Disposal.voiceWorld()
    if SC.Dialogue and type(SC.Dialogue.worldState) == "function" then return SC.Dialogue.worldState() end
end
function Disposal.contextVoice(topic, haul)
    local hour, _, rain = Disposal.voiceWorld()
    if topic == "burial.dig.start" and (tonumber(rain) or 0) >= 0.3 then return "burial.dig.rain" end
    if topic == "burn.ignite" and type(hour) == "number" and (hour >= 20 or hour < 5) then return "burn.night" end
    if topic == "burial.haul.start" then
        local group = haul and haul.outfitGroup
        if group == "law" or group == "military" or group == "fire" or group == "medic" then return "burial.haul.uniform" end
        if group == "wedding" or group == "party" or group == "santa" then return "burial.haul.dressed" end
    end
    return topic
end
Disposal.TALLY_WORDS = { [5] = "five", [10] = "ten", [15] = "fifteen", [20] = "twenty",
    [30] = "thirty", [40] = "forty", [50] = "fifty" }
function Disposal.dropVoice(body)
    local _, day = Disposal.voiceWorld()
    local baseLife = SC.BaseLife
    local context, baseId
    if baseLife and baseLife.voiceDay then context, baseId = baseLife.voiceDay(day) end
    local data = Disposal.bodyData(body)
    if not context or not baseId or not data then return "burial.haul.drop" end
    local receipts = data.LF_HaulVoiceReceipts
    if receipts ~= nil and type(receipts) ~= "table" then return "burial.haul.drop" end
    receipts = receipts or {}
    if receipts[baseId] == day then return "burial.haul.drop" end
    if receipts[baseId] == nil then
        local count = 0
        for _ in pairs(receipts) do count = count + 1 if count >= 8 then return "burial.haul.drop" end end
    end
    context.hauls = math.min(999999, context.hauls + 1)
    receipts[baseId], data.LF_HaulVoiceReceipts = day, receipts
    local word = Disposal.TALLY_WORDS[context.hauls]
    if word then return "burial.haul.tally", { word } end
    return "burial.haul.drop"
end

local function ceremonyTopic(actor, salt)
    local state = commandState(actor)
    local ritual = SC.Quirks and type(SC.Quirks.normalize) == "function"
        and SC.Quirks.normalize(state.ritual) or nil
    if type(ritual) == "table" and ritual.id and SC.Dialogue.has
        and SC.Dialogue.has("burial.ritual." .. ritual.id)
        and stableHash(salt .. ":ritual") % 100 < 50 then
        return "burial.ritual." .. ritual.id
    end
    local profile = type(state.personalityProfile) == "table" and state.personalityProfile or {}
    local voice = tostring(profile.archetype or state.personality or "practical")
    local chance = GALLOWS_CHANCE[voice] or 40
    local stress, morale = tonumber(state.stress) or 0, tonumber(state.morale) or 55
    if stress >= 65 then chance = chance + 15
    elseif morale <= 28 then chance = chance + 10
    elseif morale >= 72 then chance = chance - 10 end
    chance = math.max(0, math.min(100, chance + (validNumber(U().config("burialGallowsBias"))
        or SC.Config.defaults.burialGallowsBias)))
    return stableHash(salt .. ":gallows") % 100 < chance and "burial.gallows" or "burial.prayer"
end

local function processPendingAmen()
    if not pendingAmen or now() < pendingAmen.dueAt then return end
    local entry = pendingAmen
    pendingAmen = nil
    if entry.actor and not U().isDead(entry.actor) and SC.Dialogue
        and type(SC.Dialogue.say) == "function" then
        SC.Dialogue.say(entry.actor, "burial.amen", nil, nil, { recentLimit = 3, salt = entry.key })
    end
end

local function scheduleAmen(speaker, key)
    if stableHash(key .. ":amen") % 100 >= (validNumber(U().config("burialAmenChancePercent"))
        or SC.Config.defaults.burialAmenChancePercent) then return nil end
    local maximum = (validNumber(U().config("burialAmenDistance")) or SC.Config.defaults.burialAmenDistance)
    local speakerId = actorId(speaker)
    local ids = SC.BaseLife and type(SC.BaseLife.dutyResidentIds) == "function"
        and SC.BaseLife.dutyResidentIds() or {}
    for _, id in ipairs(ids) do
        if id ~= speakerId then
            local responder = U().resolveActor(id)
            if responder and not U().isDead(responder) and U().distance(speaker, responder) <= maximum then
                pendingAmen = { actor = responder, key = key,
                    dueAt = now() + 2000 + stableHash(key .. ":delay") % 2000 }
                return responder
            end
        end
    end
    return nil
end

-- One guaranteed closing line per grave or pyre fire: prayer or gallows humor by
-- personality and mood, sometimes an amen. Returns true when the ceremony
-- ran; the caller then queues the effect-free salute for after the native
-- pacing pause that follows the fill action.
local function ceremony(actor, grave, runtime)
    local key = grave.key
    if ceremonies[key] then return false end
    ceremonies[key] = true
    ceremonyOrder[#ceremonyOrder + 1] = key
    while #ceremonyOrder > 32 do ceremonies[table.remove(ceremonyOrder, 1)] = nil end
    if threatNearby(actor, runtime) or not SC.Dialogue or type(SC.Dialogue.say) ~= "function" then
        return false
    end
    -- A fallen companion's grave closes with their name, never a joke; a
    -- pyre gets the fire-side version of the same prayer or gallows line.
    local topic, arguments = ceremonyTopic(actor, key), nil
    if grave.fallenName then
        topic, arguments = "burial.fallen", { grave.fallenDisplayName or grave.fallenName }
    elseif grave.pyre == true then
        if topic == "burial.prayer" then topic = "burn.prayer"
        elseif topic == "burial.gallows" then topic = "burn.gallows" end
    end
    local spoken = SC.Dialogue.say(actor, topic, nil, arguments, {
        recentLimit = 4, salt = key,
    })
    if spoken == true then lastProductionSpeechAt = now() end
    scheduleAmen(actor, key)
    return true
end

-- ---------------------------------------------------------------------------
-- Shared bounded helpers
-- ---------------------------------------------------------------------------

local function zoneFor(order)
    local base = SC.BaseLife and SC.BaseLife.active and SC.BaseLife.active() or nil
    for _, zone in ipairs(base and base.zones or {}) do
        if zone.id == order.zoneId then return zone end
    end
    return nil
end

local function storageById(id)
    for _, storage in ipairs(SC.BaseLife.storageRows(nil, false)) do
        if storage.id == id then return storage end
    end
    return nil
end

local function assigned(order, id)
    for _, workerId in ipairs(order.workers or {}) do
        if workerId == id then return true end
    end
    return false
end

-- A playtest log shows why a job stopped: one line when an order's block
-- reason changes, and at most one per cooldown while it repeats. Rain, night
-- and an empty burial area are routine, so blocks stay out of the Support
-- page's diagnostic reports.
local function logBlock(order, reason)
    local text, current = tostring(reason), now()
    local last = blockLog[order.id]
    if last and last.reason == text
        and current - last.at < (validNumber(U().config("diagnosticCooldownMs"))
            or SC.Config.defaults.diagnosticCooldownMs) then return false end
    if last == nil then
        -- Bounded: forgetting old orders only costs one repeated line.
        blockLogSize = blockLogSize + 1
        if blockLogSize > 128 then blockLog, blockLogSize = {}, 1 end
    end
    blockLog[order.id] = { reason = text, at = current }
    print("[LivingFellows][production:" .. tostring(order.id) .. "] blocked: " .. text)
    return true
end

local function blockOrder(order, reason)
    metrics.blocked = metrics.blocked + 1
    SC.BaseLife.blockProductionOrder(order.id, reason)
    logBlock(order, reason)
    return false, reason, true
end

local function quotaCount(orderId)
    local count = 0
    for _ in pairs(quotaReservations[orderId] or {}) do count = count + 1 end
    return count
end

local function reserveQuota(order, id)
    if type(order) ~= "table" or type(id) ~= "string" then
        return false, "production_quota_invalid"
    end
    quotaReservations[order.id] = quotaReservations[order.id] or {}
    local rows = quotaReservations[order.id]
    if rows[id] then return true, "production_quota_reserved" end
    if (tonumber(order.completed) or 0) + quotaCount(order.id)
        >= (tonumber(order.requested) or 0) then
        return false, "production_quota_reserved"
    end
    rows[id] = true
    return true, "production_quota_reserved"
end

local function releaseQuota(orderId, id)
    local rows = orderId and quotaReservations[orderId] or nil
    if not rows then return false end
    rows[id] = nil
    if quotaCount(orderId) == 0 then quotaReservations[orderId] = nil end
    return true
end

local function orderHasUnsettledWork(orderId)
    if quotaCount(orderId) > 0 then return true end
    for _, state in pairs(actorStates) do
        if state.orderId == orderId and state.work ~= nil then return true end
    end
    return false
end

function Production.canCompleteOrder(orderId)
    if orderHasUnsettledWork(orderId) then return false end
    local base = SC.BaseLife.active()
    for _, job in ipairs(base and base.jobs or {}) do
        if job.type == "production" and type(job.target) == "table"
            and job.target.orderId == orderId and job.target.productionTools then return false end
    end
    return true
end

local function completeOrder(order, result)
    if orderHasUnsettledWork(order.id) then
        return true, "production_order_settling", false
    end
    if Disposal.queueOrderToolReturns and Disposal.queueOrderToolReturns(order, result) then
        return true, "production_tool_return_pending", false
    end
    if order.operation == "fell_trees" and type(order.settings) == "table"
        and order.settings.haulLogs == true and (tonumber(order.pendingHaul) or 0) > 0 then
        local flushed, flushReason = SC.BaseLife.flushProductionHaul(order.id)
        if flushed ~= true then return blockOrder(order, flushReason or "production_haul_pending") end
    end
    local ok, reason = SC.BaseLife.completeProductionOrder(order.id, result)
    if ok ~= true then return false, reason or "production_completion_failed", false end
    return false, "production_order_completed", true
end

local function claimActive(key, id)
    local entry = claims[key]
    return entry ~= nil and entry.actorId ~= id and entry.expiresAt > now()
end

local function claim(key, orderId, id)
    claims[key] = {
        orderId = orderId, actorId = id,
        expiresAt = now() + (validNumber(U().config("productionActionMaxMs")) or SC.Config.defaults.productionActionMaxMs),
    }
end

local function releaseClaim(key, id)
    local entry = key and claims[key] or nil
    if entry and (id == nil or entry.actorId == id) then claims[key] = nil end
end

local function scanKey(order, purpose)
    return tostring(order.id) .. ":" .. purpose
end

local function resetScan(order, purpose)
    local scan = scans[scanKey(order, purpose)]
    if scan then
        local zone = zoneFor(order)
        if zone then scan.x, scan.y = zone.x1, zone.y1 end
        scan.incomplete, scan.exhausted, scan.temporary = false, false, false
    end
end

local function scanFor(order, purpose, zone)
    local key = scanKey(order, purpose)
    local scan = scans[key]
    if not scan or scan.zoneId ~= zone.id then
        scan = {
            zoneId = zone.id, x = zone.x1, y = zone.y1, waitUntil = 0,
            incomplete = false, exhausted = false, temporary = false,
            cooldowns = {}, failures = {}, cooldownOrder = {},
        }
        scans[key] = scan
    end
    return scan
end

local function onCooldown(order, purpose, key)
    local scan = scans[scanKey(order, purpose)]
    local expires = scan and tonumber(scan.cooldowns[key]) or 0
    return expires > now(), expires == math.huge
end

local function noteCandidateFailure(order, purpose, key, reason, zone)
    zone = zone or zoneFor(order)
    if not zone or key == nil then return false end
    local scan = scanFor(order, purpose, zone)
    if scan.cooldowns[key] == nil then scan.cooldownOrder[#scan.cooldownOrder + 1] = key end
    local failures = (scan.failures[key] or 0) + 1
    scan.failures[key] = failures
    metrics.candidateFailures = metrics.candidateFailures + 1
    if failures >= (validNumber(U().config("productionCandidateMaxAttempts"))
        or SC.Config.defaults.productionCandidateMaxAttempts) then
        scan.cooldowns[key] = math.huge
        scan.exhausted = true
    else
        scan.cooldowns[key] = now() + (validNumber(U().config("productionCandidateCooldownMs"))
            or SC.Config.defaults.productionCandidateCooldownMs)
            * (2 ^ math.max(0, failures - 1))
        -- The cursor has already passed this candidate; keep the current pass
        -- from concluding that the area is empty while it cools down.
        scan.temporary = true
    end
    while #scan.cooldownOrder > 32 do
        local removed = table.remove(scan.cooldownOrder, 1)
        scan.cooldowns[removed], scan.failures[removed] = nil, nil
    end
    scan.lastFailure = tostring(reason or "candidate_failed")
    return true
end

-- Resumable row-major scan of one zone. Unloaded squares mark the pass
-- incomplete instead of proving absence; the per-call square budget keeps
-- each update bounded regardless of zone size.
local function nextZoneCandidate(order, purpose, zone, inspect, id, shared, budget)
    local scan = scanFor(order, purpose, zone)
    local current = now()
    if current < scan.waitUntil then return nil, "production_candidates_waiting", false end
    budget = math.max(1, math.floor(tonumber(budget)
        or (validNumber(U().config("productionScanSquaresPerSlice")) or SC.Config.defaults.productionScanSquaresPerSlice)))
    for _ = 1, budget do
        local x, y = scan.x, scan.y
        local square = U().gridSquare(x, y, zone.z)
        local found
        if not square then
            -- Off the ground floor the game keeps no tile where nothing is
            -- built. Over a loaded ground tile that is no tile at all, not an
            -- unloaded one; otherwise a camp area on an upper floor never
            -- finishes a pass.
            if (tonumber(zone.z) or 0) == 0 or U().gridSquare(x, y, 0) == nil then
                scan.incomplete = true
            end
        else
            local candidate = inspect(square, x, y, zone.z)
            if candidate then
                local expires = tonumber(scan.cooldowns[candidate.key]) or 0
                if expires == math.huge then scan.exhausted = true
                elseif expires > current then scan.temporary = true
                elseif not shared and claimActive(candidate.key, id) then scan.temporary = true
                else found = candidate end
            end
        end
        scan.x = scan.x + 1
        local wrapped = false
        if scan.x > zone.x2 then
            scan.x, scan.y = zone.x1, scan.y + 1
            if scan.y > zone.y2 then scan.y, wrapped = zone.y1, true end
        end
        if found then return found, "production_candidate_found", false end
        if wrapped then
            local incomplete, exhausted, temporary = scan.incomplete, scan.exhausted, scan.temporary
            scan.incomplete, scan.exhausted, scan.temporary = false, false, false
            if incomplete then
                scan.waitUntil = current + 2000
                return nil, "production_area_scan_incomplete", false
            end
            if temporary then
                scan.waitUntil = current + 2000
                return nil, "production_candidates_waiting", false
            end
            if exhausted then return nil, purpose .. "_candidates_exhausted", true end
            return nil, purpose .. "_area_empty", true
        end
    end
    return nil, "production_scan_pending", false
end

local function notBroken(item)
    if item == nil then return false end
    local broken, ok = invoke(item, "isBroken")
    return not ok or broken ~= true
end

local function hasToolTag(item, key)
    return U().itemHasTag(item, key) == true
end

local function productionCargoMarked(_, data)
    return type(data) == "table" and data[Production.CARGO_MARKER] ~= nil
end

Custody.define("production-protected-item", {
    { steps = {
        { check = function(item, _, ctx)
            if SC.WorkTransport and type(SC.WorkTransport.foreignProtected) == "function" then
                if SC.WorkTransport.foreignProtected(item, ctx.actor) then return true end
            end
        end },
    } },
    { read = function(item) return U().modData(item) end, steps = {
        { name = "production-order", variant = "presence", fallback = productionCargoMarked },
    } },
})

local function protectedItem(item, actor)
    return Custody.check("production-protected-item", item, actor)
end

Production._protectedItem = protectedItem

local function toolScore(item, key)
    if key ~= "choptree" then return 0 end
    local damage, ok = invoke(item, "getTreeDamage")
    return ok and math.max(0, tonumber(damage) or 0) or 0
end

local function betterTool(candidate, selected, key)
    if candidate == nil then return false end
    if selected == nil then return true end
    return toolScore(candidate, key) > toolScore(selected, key)
end

local function stageInventoryTool(actor, item)
    local root = U().inventory(actor)
    if root == nil or item == nil then return false, "tool_inventory_unavailable" end
    local source = select(1, invoke(item, "getContainer"))
    if source == root then return true, "tool_ready" end
    if source == nil then return false, "tool_source_unavailable" end
    if SC.WorkTransport and type(SC.WorkTransport.transferVerified) == "function" then
        local moved, reason = SC.WorkTransport.transferVerified(source, root, item, actor)
        return moved == true, reason or (moved and "tool_staged" or "tool_stage_failed")
    end
    return U().transferItemVerified(source, root, item)
end

-- Scan the actor's complete inventory tree in bounded slices, keeping the
-- strongest axe seen across slices. Native actions read tools from the root
-- inventory, so an exact nested selection is staged there before use.
local function findInventoryTool(actor, key, state)
    local root = U().inventory(actor)
    if root == nil then return nil, "failed", "tool_inventory_unavailable" end
    if not SC.PersonalItems or type(SC.PersonalItems.walkActorInventory) ~= "function" then
        local best
        for _, item in ipairs(U().inventoryItems(root, 256)) do
            if hasToolTag(item, key) and notBroken(item)
                and (not protectedItem(item, actor) or Disposal.ownsTool(actor, item, key, state))
                and betterTool(item, best, key) then best = item end
        end
        return best, best and "found" or "absent"
    end
    if state == nil then
        local best
        SC.PersonalItems.walkActorInventory(actor, function(item)
            if hasToolTag(item, key) and notBroken(item)
                and (not protectedItem(item, actor) or Disposal.ownsTool(actor, item, key, state))
                and betterTool(item, best, key) then best = item end
        end, { budget = math.huge })
        return best, best and "found" or "absent"
    end
    local scan = state.toolScan
    if type(scan) ~= "table" or scan.key ~= key or scan.root ~= root then
        scan = { key = key, root = root, cursor = 0, best = nil }
        state.toolScan = scan
    end
    local budget = math.max(1, math.floor((validNumber(U().config("campStorageItemBudget"))
        or SC.Config.defaults.campStorageItemBudget)))
    local _, complete = SC.PersonalItems.walkActorInventory(actor, function(item)
        if hasToolTag(item, key) and notBroken(item)
            and (not protectedItem(item, actor) or Disposal.ownsTool(actor, item, key, state))
            and betterTool(item, scan.best, key) then scan.best = item end
    end, { budget = budget, skip = scan.cursor })
    if complete ~= true then
        scan.cursor = scan.cursor + budget
        return nil, "pending", "production_tool_scanning"
    end
    local best = scan.best
    state.toolScan = nil
    if best == nil then return nil, "absent", "production_tool_absent" end
    local staged, stageReason = stageInventoryTool(actor, best)
    if staged ~= true then return nil, "failed", stageReason end
    return best, "found", stageReason
end

local function toolSource(actor, key, state)
    state = state or {}
    local scan = state.toolSourceScan
    if not scan or scan.key ~= key then
        scan = { key = key, rows = {}, row = 1, index = 0 }
        for _, category in ipairs(TOOL_CATEGORIES) do
            for _, storage in ipairs(SC.BaseLife.storageRows(category, true)) do
                scan.rows[#scan.rows + 1] = storage
            end
        end
        state.toolSourceScan = scan
    end
    local work, budget = 0, math.max(1, math.floor((validNumber(U().config("campStorageItemBudget"))
        or SC.Config.defaults.campStorageItemBudget)))
    while scan.row <= #scan.rows and work < budget do
        local storage = scan.rows[scan.row]
        local container = SC.BaseLife.resolveContainer(storage)
        local list, readable
        if container then list, readable = U().call(container, "getItems") end
        if not readable then list = type(container) == "table" and container.items or nil end
        if list == nil then
            scan.incomplete = true
            scan.row, scan.index, work = scan.row + 1, 0, work + 1
        elseif scan.index >= U().listSize(list) then
            scan.row, scan.index, work = scan.row + 1, 0, work + 1
        else
            local item = U().listGet(list, scan.index)
            scan.index, work = scan.index + 1, work + 1
            if item and hasToolTag(item, key) and notBroken(item)
                and not protectedItem(item, actor)
                and sourceItemAvailable(storage, U().itemType(item))
                and betterTool(item, scan.best, key) then
                scan.storage, scan.container, scan.best = storage, container, item
            end
        end
    end
    if scan.row <= #scan.rows then return nil, nil, nil, true end
    state.toolSourceScan = nil
    if scan.best and U().inventoryContains(scan.container, scan.best) == true
        and notBroken(scan.best) and not protectedItem(scan.best, actor)
        and sourceItemAvailable(scan.storage, U().itemType(scan.best)) then
        return scan.storage, scan.container, scan.best, false
    end
    return nil, nil, nil, false,
        scan.incomplete and "production_tool_storage_unloaded" or "missing_tool:" .. key
end

local function fetchTool(actor, order, state, key)
    if not SC.BaseWork or type(SC.BaseWork.withdrawFromStorage) ~= "function" then
        return blockOrder(order, "base_work_unavailable")
    end
    if type(state.borrowedTools) == "table" and state.borrowedTools[key] then
        -- A broken or superseded loan must go home before a replacement can
        -- use this key; overwriting its receipt would strand the original.
        state.toolFetch = nil
        state.toolReturn = { key = key }
        return true, "production_tool_return_pending"
    end
    local pending = state.toolFetch
    if pending and (pending.key ~= key or U().inventoryContains(pending.container, pending.item) ~= true) then
        pending, state.toolFetch = nil, nil
    end
    if not pending then
        local storage, container, item, searching, why = toolSource(actor, key, state)
        if searching then return true, "production_tool_scanning" end
        if not storage then return blockOrder(order, why or "missing_tool:" .. key) end
        pending = { key = key, storage = storage, container = container, item = item }
        state.toolFetch = pending
    end
    state.phase = "fetching_tool"
    local ok, reason = SC.BaseWork.withdrawFromStorage(actor, state, pending.storage,
        pending.container, pending.item)
    if ok == true and reason == "base_supply_taken" then
        state.borrowedTools = state.borrowedTools or {}
        state.borrowedTools[key] = { key = key, storage = pending.storage,
            container = pending.container, item = pending.item }
        Disposal.saveToolLoan(actor, order, state, key, pending)
        state.toolFetch = nil
        return true, "production_tool_taken"
    end
    if ok ~= true then
        pending.failures = (pending.failures or 0) + 1
        pending.lastFailure = reason or "production_tool_fetch_failed"
        local authoritative = pending.lastFailure == "base_storage_unloaded"
            or pending.lastFailure == "base_storage_changed"
            or pending.lastFailure == "base_storage_withdrawals_disabled"
            or pending.lastFailure == "base_supply_moved"
            or pending.lastFailure == "base_supply_reserved"
            or pending.lastFailure == "destination_full"
        if authoritative or pending.failures >= (validNumber(U().config("productionCandidateMaxAttempts"))
            or SC.Config.defaults.productionCandidateMaxAttempts) then
            state.toolFetch = nil
            return blockOrder(order, pending.lastFailure)
        end
        return false, pending.lastFailure
    end
    pending.failures, pending.lastFailure = 0, nil
    return true, reason
end

local function scheduleToolReturn(state, key, completion)
    local borrowed = type(state.borrowedTools) == "table" and state.borrowedTools[key] or nil
    if not borrowed then return false end
    state.toolReturn = { key = key, completion = completion }
    return true
end

local function returnBorrowedTool(actor, order, state)
    local pending = state.toolReturn
    if type(pending) ~= "table" then return nil end
    local borrowed = type(state.borrowedTools) == "table"
        and state.borrowedTools[pending.key] or nil
    if not borrowed then
        state.toolReturn = nil
        if pending.completion then return completeOrder(order, pending.completion) end
        return true, "production_tool_already_returned"
    end
    if not SC.BaseWork or type(SC.BaseWork.returnToStorage) ~= "function" then
        return blockOrder(order, "base_work_unavailable")
    end
    state.phase = "returning_tool"
    local ok, reason, destination, container = SC.BaseWork.returnToStorage(actor, state, borrowed.storage,
        borrowed.container, borrowed.item)
    if destination and container and destination ~= borrowed.storage then
        borrowed.storage, borrowed.container = destination, container
        local loans = state.job and state.job.target and state.job.target.productionTools
        local receipt = loans and loans[pending.key]
        if receipt then receipt.sourceStorageId = destination.id end
        if SC.BaseLife.noteWorkOwnershipMutation then SC.BaseLife.noteWorkOwnershipMutation() end
    end
    if ok == true and reason == "base_supply_returned" then
        Disposal.clearToolLoan(order, state, pending.key, borrowed.item)
        state.borrowedTools[pending.key] = nil
        state.toolReturn = nil
        if pending.blocker then return blockOrder(order, pending.blocker) end
        if pending.completion then return completeOrder(order, pending.completion) end
        return true, "production_tool_returned"
    end
    if ok ~= true then
        pending.failures = (pending.failures or 0) + 1
        pending.lastFailure = reason or "base_supply_return_failed"
        local authoritative = pending.lastFailure == "base_storage_unloaded"
            or pending.lastFailure == "base_storage_changed"
            or pending.lastFailure == "borrowed_supply_missing"
            or pending.lastFailure == "destination_full"
        if authoritative or pending.failures >= (validNumber(U().config("productionCandidateMaxAttempts"))
            or SC.Config.defaults.productionCandidateMaxAttempts) then
            return blockOrder(order, pending.lastFailure)
        end
        return false, pending.lastFailure
    end
    pending.failures, pending.lastFailure = 0, nil
    return true, reason
end

-- Tool loans are exact saved identities, independent of a controller's Lua
-- session. The ordinary physical storage actions perform both directions.
function Disposal.ownsTool(actor, item, key, state)
    state = state or actorStates[actor]
    local receipt = state and state.job and state.job.target
        and state.job.target.productionTools and state.job.target.productionTools[key]
    local data = item and U().modData(item)
    local nativeId = item and (invoke(item, "getID"))
    return type(receipt) == "table" and receipt.workerId == actorId(actor)
        and type(data) == "table" and data[Production.CARGO_MARKER] == state.orderId
        and data.LF_ProductionToolKey == key
        and (receipt.stableId and U().itemStableId(item, false) == receipt.stableId
            or not receipt.stableId and nativeId ~= nil
                and tonumber(receipt.itemId) == tonumber(nativeId))
end

function Disposal.saveToolLoan(actor, order, state, key, pending)
    local target = state.job and state.job.target
    if type(target) ~= "table" then return end
    target.productionTools = target.productionTools or {}
    target.productionTools[key] = { itemId = select(1, invoke(pending.item, "getID")),
        itemType = U().itemType(pending.item), sourceStorageId = pending.storage.id,
        workerId = actorId(actor), stableId = U().itemStableId(pending.item, true) }
    local data = U().modData(pending.item)
    if type(data) == "table" then
        data[Production.CARGO_MARKER], data.LF_ProductionToolKey = order.id, key
    end
    if SC.BaseLife.noteWorkOwnershipMutation then SC.BaseLife.noteWorkOwnershipMutation() end
end

function Disposal.clearToolLoan(order, state, key, item)
    local target = state.job and state.job.target
    if target and type(target.productionTools) == "table" then
        target.productionTools[key] = nil
        local any
        for _ in pairs(target.productionTools) do any = true break end
        if not any then target.productionTools = nil end
    end
    local data = item and U().modData(item)
    if type(data) == "table" and data[Production.CARGO_MARKER] == order.id
        and data.LF_ProductionToolKey == key then
        data[Production.CARGO_MARKER], data.LF_ProductionToolKey = nil, nil
    end
    if SC.BaseLife.noteWorkOwnershipMutation then SC.BaseLife.noteWorkOwnershipMutation() end
end

function Disposal.restoreToolLoans(actor, order, state, job)
    local loans = type(job.target) == "table" and job.target.productionTools
    if type(loans) ~= "table" then return true end
    state.borrowedTools = state.borrowedTools or {}
    for key, receipt in pairs(loans) do
        if not state.borrowedTools[key] then
            if type(receipt) ~= "table" or receipt.workerId ~= actorId(actor) then
                return false, "production_tool_loan_owner_unknown"
            end
            local scan = state.toolLoanScan
            if not scan or scan.key ~= key then
                scan = { key = key, cursor = 0 }
                state.toolLoanScan = scan
            end
            local budget = math.max(1, math.floor((validNumber(U().config("campStorageItemBudget"))
                or SC.Config.defaults.campStorageItemBudget)))
            local function matches(item)
                local data = U().modData(item)
                local nativeId = (invoke(item, "getID"))
                return U().itemType(item) == receipt.itemType
                    and (receipt.stableId and U().itemStableId(item, false) == receipt.stableId
                        or not receipt.stableId and nativeId ~= nil
                            and tonumber(nativeId) == tonumber(receipt.itemId))
            end
            local found, complete
            if SC.PersonalItems and SC.PersonalItems.walkActorInventory then
                local visited
                visited, complete = SC.PersonalItems.walkActorInventory(actor, function(item)
                    if matches(item) then
                        if found and found ~= item then scan.ambiguous = true end
                        found = item
                    end
                end, { budget = budget, skip = scan.cursor })
            else
                local list = U().inventoryItems(U().inventory(actor), 1024)
                for _, item in ipairs(list) do if matches(item) then found = item end end
                complete = #list < 1024
            end
            if found then
                if scan.found and scan.found ~= found then scan.ambiguous = true end
                scan.found = found
            end
            if not complete then
                scan.cursor = scan.cursor + budget
                return nil, "production_tool_loan_scanning"
            end
            if scan.ambiguous then return false, "production_tool_loan_ambiguous" end
            local storage = SC.BaseLife.storage(receipt.sourceStorageId)
            local container = storage and SC.BaseLife.resolveContainer(storage)
            if scan.found then
                if not Disposal.toolInActor(actor, scan.found) then
                    state.toolLoanScan = nil
                    return nil, "production_tool_loan_changed"
                end
                local staged, reason = stageInventoryTool(actor, scan.found)
                if not staged then return false, reason end
                receipt.itemId = select(1, invoke(scan.found, "getID"))
                state.borrowedTools[key] = { key = key, item = scan.found,
                    storage = storage, container = container }
                state.toolLoanScan = nil
            elseif not container then return false, "production_tool_source_unloaded"
            else
                -- A save before the withdrawal or after its return can leave
                -- the receipt while the exact item already belongs to storage.
                local list = select(1, invoke(container, "getItems"))
                if list == nil then return false, "production_tool_source_unloaded" end
                scan.sourceIndex = scan.sourceIndex or 0
                local count = U().listSize(list)
                for _ = 1, budget do
                    if scan.sourceIndex >= count then break end
                    local item = U().listGet(list, scan.sourceIndex)
                    scan.sourceIndex = scan.sourceIndex + 1
                    if item and matches(item) then
                        Disposal.clearToolLoan(order, state, key, item)
                        state.toolLoanScan = nil
                        return nil, "production_tool_already_returned"
                    end
                end
                if scan.sourceIndex < count then return nil, "production_tool_loan_scanning" end
                return false, "production_tool_loan_missing"
            end
        end
    end
    return true
end

function Disposal.toolInActor(actor, item)
    local root, container = U().inventory(actor), select(1, invoke(item, "getContainer"))
    for _ = 1, 32 do
        if container == root then return U().inventoryContains(container, item) == true end
        if not container or U().inventoryContains(container, item) ~= true then return false end
        item = select(1, invoke(container, "getContainingItem"))
        if not item then return false end
        container = select(1, invoke(item, "getContainer"))
    end
    return false
end

function Disposal.queueOrderToolReturns(order, completion)
    local pending = false
    for actor, state in pairs(actorStates) do
        if state.orderId == order.id then
            for key in pairs(state.borrowedTools or {}) do
                state.toolReturn = state.toolReturn or { key = key, completion = completion }
                pending = true
                break
            end
        end
    end
    return pending
end

local function cargoOrder(item)
    local data = U().modData(item)
    return type(data) == "table" and data[Production.CARGO_MARKER] or nil
end

local function noteOwnershipMutation()
    if SC.BaseLife and type(SC.BaseLife.noteWorkOwnershipMutation) == "function" then
        SC.BaseLife.noteWorkOwnershipMutation()
    end
end

local function markCargo(item, orderId)
    local data = U().modData(item)
    if type(data) ~= "table" then return false end
    if data[Production.CARGO_MARKER] == orderId then return true end
    data[Production.CARGO_MARKER] = orderId
    if data[Production.CARGO_MARKER] ~= orderId then return false end
    noteOwnershipMutation()
    return true
end

local function clearCargo(item, orderId)
    local data = U().modData(item)
    if type(data) == "table" and data[Production.CARGO_MARKER] == orderId then
        data[Production.CARGO_MARKER] = nil
        noteOwnershipMutation()
        return true
    end
    return false
end

local function markedCargo(inventory, orderId, itemType)
    for _, item in ipairs(U().inventoryItems(inventory, math.huge)) do
        if cargoOrder(item) == orderId and (itemType == nil or U().itemType(item) == itemType) then
            return item
        end
    end
    return nil
end

local function itemKey(item)
    local stable = type(U().itemStableId) == "function" and U().itemStableId(item, true) or nil
    if stable ~= nil then return "stable:" .. tostring(stable) end
    local id, ok = invoke(item, "getID")
    if ok and id ~= nil then return "native:" .. tostring(id) end
    return tostring(item)
end

local function sawReceiptFor(actor, orderId)
    local data = actor and U().modData(actor) or nil
    local receipt = type(data) == "table" and data[Production.SAW_RECEIPT] or nil
    if type(receipt) ~= "table" or receipt.orderId ~= orderId
        or tonumber(receipt.beforeCount) == nil then return nil end
    return receipt
end

local function writeSawReceipt(actor, order, log, before)
    local data = U().modData(actor)
    if type(data) ~= "table" then return false end
    local count, ids = 0, {}
    for key, present in pairs(type(before) == "table" and before or {}) do
        if present == true then
            count = count + 1
            ids[#ids + 1] = "|" .. tostring(key)
        end
    end
    table.sort(ids)
    data[Production.SAW_RECEIPT] = {
        orderId = order.id, logKey = itemKey(log), beforeCount = count,
        beforeIds = table.concat(ids) .. (#ids > 0 and "|" or ""), startedAt = now(),
    }
    noteOwnershipMutation()
    return true
end

local function clearSawReceipt(actor, orderId)
    local data = actor and U().modData(actor) or nil
    local receipt = type(data) == "table" and data[Production.SAW_RECEIPT] or nil
    if type(receipt) == "table" and (orderId == nil or receipt.orderId == orderId) then
        data[Production.SAW_RECEIPT] = nil
        noteOwnershipMutation()
        return true
    end
    return false
end

local function workActive(actor, kind)
    local native = natives()
    return native and type(native.isWorkActive) == "function" and native.isWorkActive(actor) == true
        and type(native.workKind) == "function" and native.workKind(actor) == kind
end

local function finishWork(actor)
    local native = natives()
    if not native or type(native.finishWork) ~= "function" then return false, "work_finish_unavailable" end
    local called, finished, reason = pcall(native.finishWork, actor)
    if not called then return false, tostring(finished) end
    return finished == true, reason
end

local function cancelWork(actor, reason)
    local native = natives()
    if not native or type(native.cancelWork) ~= "function" then return false, "work_cancel_unavailable" end
    local called, cancelled, detail = pcall(native.cancelWork, actor, reason)
    if not called then return false, tostring(cancelled) end
    return cancelled == true, detail
end

local function actionTimedOut(state)
    return now() - (state.work.startedAt or now()) > (validNumber(U().config("productionActionMaxMs"))
        or SC.Config.defaults.productionActionMaxMs)
end

local function enduranceSufficient(actor)
    local value, ok = invoke(actor, "isEnduranceSufficientForAction")
    return not ok or value ~= false
end

local function rest(actor, order, state, topic, runtime)
    local current = now()
    if state.restUntil == nil then
        state.restUntil = current + (validNumber(U().config("productionRestMaxMs")) or SC.Config.defaults.productionRestMaxMs)
        U().stop(actor)
        if topic then speak(actor, topic, nil, "rest:" .. tostring(current), runtime) end
    end
    if enduranceSufficient(actor) then
        state.restUntil = nil
        return nil
    end
    if current >= state.restUntil then
        state.restUntil = nil
        return blockOrder(order, "worker_exhausted")
    end
    state.phase = "resting"
    return true, "production_resting"
end

local function avoided(value, avoid)
    local x, y, z = U().position(value)
    if x == nil then return false end
    for _, point in ipairs(avoid or {}) do
        if math.floor(x) == point.x and math.floor(y) == point.y
            and math.floor(z or 0) == (point.z or 0) then
            return true
        end
    end
    return false
end

local function freeAdjacent(square, actor, avoid, cardinalOnly)
    local x, y, z = U().position(square)
    if x == nil then return nil end
    local best, bestDistance
    for _, offset in ipairs({
        { -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 },
        { -1, -1 }, { 1, -1 }, { -1, 1 }, { 1, 1 },
    }) do
        local candidate = (not cardinalOnly or math.abs(offset[1]) + math.abs(offset[2]) == 1)
            and U().gridSquare(x + offset[1], y + offset[2], z) or nil
        local tree = candidate and select(1, invoke(candidate, "getTree")) or nil
        if candidate and tree == nil and U().isSquareFree(candidate)
            and not avoided(candidate, avoid) then
            local distance = U().distance(actor, candidate)
            if bestDistance == nil or distance < bestDistance then
                best, bestDistance = candidate, distance
            end
        end
    end
    return best
end

local function adjacentTo(actor, square, cardinalOnly)
    local ax, ay, az = U().position(actor)
    local sx, sy, sz = U().position(square)
    if ax == nil or sx == nil then return false end
    if math.floor(az or 0) ~= math.floor(sz or 0) then return false end
    local dx = math.abs(math.floor(ax) - math.floor(sx))
    local dy = math.abs(math.floor(ay) - math.floor(sy))
    if cardinalOnly then return dx + dy == 1 end
    return math.max(dx, dy) == 1
end

-- Work stands beside its target square: trees and grave pits are never the
-- worker's own square, and callers may exclude further squares (a grave's
-- second half). Paths stay inside the camp area like gathering; work bound to
-- an area in the reach band (reach) may also cross the bounded band around
-- it. A worker dragging a body asks for a route without climbs or stairs.
local function approachSquare(actor, square, action, avoid, reach, dragging, prefer)
    if not SC.Navigation or type(SC.Navigation.requestAny) ~= "function" then
        return "failed", "navigation_unavailable"
    end
    local treeWork = action == "move_to_production_tree"
    local bodyWork = action == "move_to_production_body"
    local graveWork = action == "move_to_production_grave"
        or action == "drag_body_to_grave"
    local graveInRoom = graveWork and select(1, invoke(square, "isInARoom")) == true
    local offered = type(SC.Navigation.interactionTargets) == "function"
        and SC.Navigation.interactionTargets(actor, square,
            (graveWork or bodyWork) and { requireDirectAccess = true } or nil) or {}
    local targets = {}
    for _, target in ipairs(type(offered) == "table" and offered or {}) do
        -- Navigation's generic interaction helper may offer the object's own
        -- square when all neighboring squares look blocked. A tree or grave
        -- pit is never a valid work position, even if isSquareFree says yes.
        local standingTree = select(1, invoke(target, "getTree"))
        local tx, ty = U().position(target)
        local sx, sy = U().position(square)
        local cardinal = tx ~= nil and sx ~= nil
            and math.abs(math.floor(tx) - math.floor(sx))
                + math.abs(math.floor(ty) - math.floor(sy)) == 1
        local nativeReach, reachKnown = true, false
        if bodyWork then
            nativeReach, reachKnown = invoke(target, "canReachTo", square)
        end
        local targetInRoom = graveWork and select(1, invoke(target, "isInARoom")) == true
        if not U().sameSquare(target, square) and standingTree == nil
            and (not treeWork and not bodyWork or cardinal)
            and (not bodyWork or not reachKnown or nativeReach == true)
            and (not graveWork or
                (cardinal and targetInRoom == graveInRoom))
            and not avoided(target, avoid) then
            targets[#targets + 1] = target
        end
    end
    if #targets == 0 and not graveWork and not bodyWork then
        local free = freeAdjacent(square, actor, avoid, treeWork)
        targets = free and { free } or {}
    end
    if #targets == 0 then return "failed", "production_approach_missing" end
    -- A preferred side (a unit vector from the work square) keeps only the
    -- standing tiles on that side when any exist.
    if type(prefer) == "table" and tonumber(prefer.dx) and tonumber(prefer.dy) then
        local sx, sy = U().position(square)
        local preferred = {}
        for _, target in ipairs(targets) do
            local tx, ty = U().position(target)
            if tx ~= nil and sx ~= nil and (math.floor(tx) - math.floor(sx)) * prefer.dx
                + (math.floor(ty) - math.floor(sy)) * prefer.dy >= 0.7 then
                preferred[#preferred + 1] = target
            end
        end
        if #preferred > 0 then targets = preferred end
    end
    local accepted, reason, reached = SC.Navigation.requestAny(actor, targets, "walk", {
        action = action, targetSquare = square, arrivalDistance = treeWork and 0.45 or 0.3,
        requireSameSquare = not treeWork, workCampOnly = true,
        workReach = reach == true, draggingBody = dragging == true or nil,
    })
    if accepted ~= true then
        if transientRejection(reason) then return "pending", reason end
        return "failed", reason or "production_approach_failed"
    end
    -- Tile adjacency alone is not arrival: the actor can be at the edge of
    -- that tile while Navigation still owns an approach around vegetation.
    -- Starting a work animation there cuts off the retained movement route.
    local actorSquare = U().squareOf(actor)
    local nativeReach, reachKnown = true, false
    if bodyWork and actorSquare then
        nativeReach, reachKnown = invoke(actorSquare, "canReachTo", square)
    end
    if adjacentTo(actor, square, treeWork or bodyWork) and reached ~= nil
        and U().sameSquare(actor, reached) then
        if not bodyWork or not reachKnown or nativeReach == true then
            return "arrived", "production_in_range"
        end
    end
    return "pending", reason or "production_approaching"
end

local function visualStatus(actor)
    local native = natives()
    if not native then return nil end
    if type(native.visualStatus) ~= "function" then
        return type(native.dispatch) == "function" and "unavailable" or nil
    end
    local ok, value = pcall(native.visualStatus, actor, "loot_container")
    return ok and value or "unavailable"
end

local function clearVisual(actor)
    local native = natives()
    if native and type(native.clearVisual) == "function" then
        SC.Call.checked("production", "clear-visual", native.clearVisual, actor)
    end
end

-- The same effect-free loot pose base hauling plays before a verified
-- storage transfer. Returns "done", "pending" or "failed".
local function lootPose(actor, state, context)
    if state.visualAt ~= nil then
        local status = visualStatus(actor)
        if status == "active" then return "pending", "production_storage_looting" end
        state.visualAt = nil
        if status == "completed" then clearVisual(actor) return "done" end
        if status == nil or status == "none" then return "done" end
        return "failed", "production_storage_animation_" .. tostring(status)
    end
    if SC.Navigation and type(SC.Navigation.cancel) == "function" then
        SC.Call.checkedUnless("production", "storage-loot-path", false,
            SC.Navigation.cancel, actor, "production_storage_interaction")
    end
    local native = natives()
    if native and type(native.stopDirect) == "function" then SC.Call.checked("production", "storage-loot-motion", native.stopDirect, actor)
    else U().stop(actor) end
    local accepted = U().move(actor, "walk", context)
    if accepted ~= true then return "failed", "production_storage_action_rejected" end
    local status = visualStatus(actor)
    if status == "active" then
        state.visualAt = now()
        return "pending", "production_storage_looting"
    end
    if status == "completed" then clearVisual(actor) end
    return "done"
end

local function depositCargo(actor, order, state, item, runtime)
    local storage = storageById(order.destinationStorageId)
    if not storage or storage.deposits == false then
        return blockOrder(order, "destination_storage_invalid")
    end
    local category = storage.category
    local container, object
    local candidates = { storage }
    for _, alternative in ipairs(SC.BaseLife.depositStorageRows(category)) do
        if alternative.id ~= storage.id then candidates[#candidates + 1] = alternative end
    end
    for _, candidate in ipairs(candidates) do
        local candidateContainer, candidateObject = SC.BaseLife.resolveContainer(candidate)
        if candidateContainer and candidateObject
            and SC.WorkTransport.hasRoom(candidateContainer, actor, item) == true then
            storage, container, object = candidate, candidateContainer, candidateObject
            break
        end
    end
    if not container then return blockOrder(order, "destination_full") end
    if order.destinationStorageId ~= storage.id then
        order.destinationStorageId, order.updatedAt = storage.id, now()
    end
    state.phase = "depositing"
    local atStorage, targets, accessReason = U().directInteractionAccess(actor, object)
    if atStorage ~= true then
        if accessReason == "no_interaction_targets" then
            return blockOrder(order, accessReason)
        end
        local accepted, reason = SC.Navigation.requestAny(actor, targets, "walk", {
            action = "move_to_base_storage", targetSquare = U().squareOf(object),
            object = object, arrivalDistance = 0.35, requireSameSquare = true,
            continuousApproach = true, workCampOnly = true, workReach = true,
        })
        if accepted ~= true then return blockOrder(order, reason or "production_storage_unreachable") end
        return true, reason or "production_moving_to_storage"
    end
    local pose, poseReason = lootPose(actor, state, {
        action = "loot_container", container = container, item = item, baseStorage = true,
    })
    if pose == "pending" then return true, poseReason end
    if pose == "failed" then return false, poseReason end
    local moved, reason = SC.WorkTransport.transferVerified(U().inventory(actor), container, item, actor)
    if moved ~= true then return false, reason or "production_deposit_failed" end
    clearCargo(item, order.id)
    SC.BaseLife.recordProductionProgress(order.id, 1)
    if order.operation == "saw_planks" then
        speak(actor, "work.saw.done", nil, itemKey(item), runtime)
    end
    return true, "production_deposited"
end

local function countItems(square, itemType, limit)
    local list, ok = invoke(square, "getWorldObjects")
    if not ok and type(square) == "table" then list, ok = square.worldItems, true end
    if not ok or list == nil then return 0 end
    local count = 0
    U().each(list, limit or 64, function(worldItem)
        local item, itemOk = invoke(worldItem, "getItem")
        if not itemOk and type(worldItem) == "table" then item = worldItem.item end
        if item and U().itemType(item) == itemType then count = count + 1 end
    end)
    return count
end

-- ---------------------------------------------------------------------------
-- Fell trees
-- ---------------------------------------------------------------------------

local function treeOn(square)
    local tree, ok = invoke(square, "getTree")
    if ok and tree ~= nil then return tree end
    return nil
end

local function treeInWorld(tree)
    local index, ok = invoke(tree, "getObjectIndex")
    return ok and tonumber(index) ~= nil and tonumber(index) >= 0
end

local function treeHealth(tree)
    local value, ok = invoke(tree, "getHealth")
    return ok and tonumber(value) or nil
end

local function inspectTree(square, x, y, z)
    local tree = treeOn(square)
    if not tree or not treeInWorld(tree) then return nil end
    local size, sizeOk = invoke(tree, "getSize")
    if sizeOk and tonumber(size) ~= nil
        and tonumber(size) < (validNumber(U().config("productionMinimumTreeSize"))
            or SC.Config.defaults.productionMinimumTreeSize) then return nil end
    return { key = "tree:" .. pointKey(x, y, z), x = x, y = y, z = z, tree = tree }
end

local function standingTreeCount(zone)
    local count = 0
    for y = zone.y1, zone.y2 do
        for x = zone.x1, zone.x2 do
            local square = U().gridSquare(x, y, zone.z)
            if square and inspectTree(square, x, y, zone.z) then count = count + 1 end
        end
    end
    return count
end

-- A new logging order chooses from all Lumber areas without making the player
-- micromanage an area selector.  Visible standing trees are supply; unfinished
-- tree counts on existing orders are commitments.  The stable id tie-break is
-- deliberate so the same world state produces the same choice after reload.
function Production.selectProductionZone(operation, zones, orders)
    if operation ~= "fell_trees" then return nil end
    local commitments = {}
    for _, order in ipairs(type(orders) == "table" and orders or {}) do
        if order.operation == "fell_trees"
            and order.state ~= "completed" and order.state ~= "cancelled" then
            commitments[order.zoneId] = (commitments[order.zoneId] or 0)
                + math.max(0, (tonumber(order.requested) or 0)
                    - (tonumber(order.completed) or 0))
        end
    end
    local best, bestAvailable, bestCommitment, bestTrees
    for _, zone in ipairs(type(zones) == "table" and zones or {}) do
        local trees = standingTreeCount(zone)
        local commitment = commitments[zone.id] or 0
        local available = trees - commitment
        if best == nil or available > bestAvailable
            or (available == bestAvailable and commitment < bestCommitment)
            or (available == bestAvailable and commitment == bestCommitment
                and trees > bestTrees)
            or (available == bestAvailable and commitment == bestCommitment
                and trees == bestTrees and tostring(zone.id) < tostring(best.id)) then
            best, bestAvailable, bestCommitment, bestTrees =
                zone, available, commitment, trees
        end
    end
    return best
end

local function pollChop(actor, order, state, context)
    local work = state.work
    local current = now()
    if workActive(actor, "chop_tree") then
        local health = treeHealth(work.tree)
        if health ~= nil and work.lastHealth ~= nil and health < work.lastHealth then
            -- Our own emulated hit already moved lastHealth; any further drop
            -- came from vanilla's animation event, so native events work.
            chopSession.native, chopSession.fallback = true, false
            work.lastProgressAt = current
        end
        if health ~= nil then work.lastHealth = health end
        claim(work.key, order.id, context.actorId)
        if current - work.startedAt > (validNumber(U().config("productionChopMaxMs"))
            or SC.Config.defaults.productionChopMaxMs) then
            local cancelled, cancelReason = cancelWork(actor, "production_chop_timeout")
            if cancelled ~= true then return false, cancelReason or "chop_cancel_failed" end
            state.work, state.target = nil, nil
            releaseQuota(order.id, context.actorId)
            releaseClaim(work.key, context.actorId)
            noteCandidateFailure(order, "tree", work.key, "chop_timeout")
            return false, "chop_timeout"
        end
        if not chopSession.native
            and current - work.lastProgressAt >= (validNumber(U().config("productionChopStallMs"))
                or SC.Config.defaults.productionChopStallMs) then
            chopSession.fallback = true
        end
        if chopSession.fallback and not chopSession.native
            and current - (work.lastEmulatedAt or 0) >= (validNumber(U().config("productionChopFallbackHitMs"))
                or SC.Config.defaults.productionChopFallbackHitMs) then
            work.lastEmulatedAt = current
            local native = natives()
            local emulated = native and type(native.emulateWorkEvent) == "function"
                and native.emulateWorkEvent(actor, "chop_tree", "ChopTree")
            if emulated == true then
                metrics.emulatedChopHits = metrics.emulatedChopHits + 1
                local after = treeHealth(work.tree)
                if after ~= nil and (work.lastHealth == nil or after < work.lastHealth) then
                    work.lastProgressAt = current
                end
                if after ~= nil then work.lastHealth = after end
            end
        end
        return true, "production_chopping"
    end
    local finished, finishReason = finishWork(actor)
    if finished ~= true then return false, finishReason or "chop_finish_failed" end
    state.work = nil
    releaseClaim(work.key, context.actorId)
    local square = U().gridSquare(work.x, work.y, work.z)
    local felled = not treeInWorld(work.tree) or (square ~= nil and treeOn(square) ~= work.tree)
    if work.tool and not notBroken(work.tool) then
        speak(actor, "work.tool.broken", { U().itemPhrase(work.tool, true) },
            "broken:" .. tostring(work.startedAt), context.runtime)
    end
    if not felled then
        releaseQuota(order.id, context.actorId)
        state.target = nil
        if not enduranceSufficient(actor) then
            local handled, reason, terminal = rest(actor, order, state, "work.fell.tired",
                context.runtime)
            if handled ~= nil then return handled, reason, terminal end
        end
        noteCandidateFailure(order, "tree", work.key, "chop_interrupted")
        return false, "chop_interrupted"
    end
    state.target = nil
    local logs = square and math.max(0, countItems(square, "Base.Log", 64) - (work.logsBefore or 0)) or 0
    metrics.treesFelled = metrics.treesFelled + 1
    SC.BaseLife.recordProductionProgress(order.id, 1)
    releaseQuota(order.id, context.actorId)
    SC.BaseLife.noteProductionCounter("treesFelled", 1)
    if SC.Diary and type(SC.Diary.noteWork) == "function" then
        pcall(SC.Diary.noteWork, actor, "trees", 1)
    end
    if logs > 0 then
        SC.BaseLife.noteProductionCounter("logsDropped", logs)
        if type(order.settings) == "table" and order.settings.haulLogs == true then
            local linked, linkReason = SC.BaseLife.linkProductionHaul(order.id, logs)
            state.haulBlocker = linked ~= true and linkReason or nil
        end
    end
    speak(actor, "work.fell.timber", nil, work.key, context.runtime)
    resetScan(order, "tree")
    if order.completed >= order.requested then return completeOrder(order, "trees_felled") end
    return true, "production_tree_felled"
end

local function updateFell(actor, order, state, context)
    if state.work and state.work.kind == "chop_tree" then
        return pollChop(actor, order, state, context)
    end
    if order.completed >= order.requested then return completeOrder(order, "trees_felled") end
    if state.restUntil ~= nil or not enduranceSufficient(actor) then
        local handled, reason, terminal = rest(actor, order, state, "work.fell.tired", context.runtime)
        if handled ~= nil then return handled, reason, terminal end
    end
    local axe, toolStatus, toolReason = findInventoryTool(actor, "choptree", state)
    if toolStatus == "pending" then return true, toolReason end
    if toolStatus == "failed" then return false, toolReason, true end
    if not axe or state.toolFetch then
        return fetchTool(actor, order, state, "choptree")
    end
    -- Tagged improvised tools can have only one point of tree damage.  Compare
    -- a newly selected carried tool with camp storage once, then fetch the
    -- stronger option before committing to what may otherwise be dozens of
    -- native chop cycles.
    if state.evaluatedChopTool ~= axe
        and not (state.borrowedTools and state.borrowedTools.choptree) then
        local storage, container, stored, searching = toolSource(actor, "choptree", state)
        if searching then return true, "production_tool_scanning" end
        state.evaluatedChopTool = axe
        if betterTool(stored, axe, "choptree") then
            state.toolFetch = {
                key = "choptree", storage = storage, container = container, item = stored,
            }
            return fetchTool(actor, order, state, "choptree")
        end
    end
    local zone = zoneFor(order)
    if not zone then return blockOrder(order, "invalid_production_zone") end
    local target = state.target
    if target then
        local square = U().gridSquare(target.x, target.y, target.z)
        if not square or not treeInWorld(target.tree) or treeOn(square) ~= target.tree then
            releaseClaim(target.key, context.actorId)
            target, state.target = nil, nil
        end
    end
    if not target then
        state.phase = "seeking"
        local candidate, reason, terminal = nextZoneCandidate(order, "tree", zone, inspectTree,
            context.actorId, false)
        if not candidate then
            if terminal then return blockOrder(order, reason) end
            return true, reason
        end
        claim(candidate.key, order.id, context.actorId)
        state.target, target = candidate, candidate
    end
    local square = U().gridSquare(target.x, target.y, target.z)
    if not square then return false, "production_target_unloaded" end
    if lumberNight() and (SC.BaseLife.policies() or {}).workOutsideAtNight ~= true
        and SC.BaseLife.isOutdoorSquare(square) == true then
        -- Not a failure: rewind so the same tree is found again at dawn.
        releaseClaim(target.key, context.actorId)
        state.target = nil
        resetScan(order, "tree")
        return blockOrder(order, "lumber_night")
    end
    state.phase = "approaching"
    local approach, approachReason = approachSquare(actor, square, "move_to_production_tree",
        nil, true)
    if approach == "failed" then
        noteCandidateFailure(order, "tree", target.key, approachReason)
        releaseClaim(target.key, context.actorId)
        state.target = nil
        return false, approachReason
    end
    if approach ~= "arrived" then return true, approachReason end
    if threatNearby(actor, context.runtime) then return false, "unsafe_area" end
    local health = treeHealth(target.tree)
    local reserved, reserveReason = reserveQuota(order, context.actorId)
    if reserved ~= true then
        releaseClaim(target.key, context.actorId)
        state.target = nil
        if order.completed >= order.requested then return completeOrder(order, "trees_felled") end
        return true, reserveReason
    end
    local accepted, reason = U().move(actor, "walk", {
        action = "chop_tree", tree = target.tree, tool = axe, targetSquare = square,
    })
    if accepted ~= true and transientRejection(reason) then
        releaseQuota(order.id, context.actorId)
        return true, reason
    end
    if accepted ~= true or not workActive(actor, "chop_tree") then
        releaseQuota(order.id, context.actorId)
        noteCandidateFailure(order, "tree", target.key, reason)
        releaseClaim(target.key, context.actorId)
        state.target = nil
        return false, reason or "production_chop_rejected"
    end
    local current = now()
    state.work = {
        kind = "chop_tree", tree = target.tree, tool = axe, key = target.key,
        x = target.x, y = target.y, z = target.z, startedAt = current,
        lastHealth = health, lastProgressAt = current,
        logsBefore = countItems(square, "Base.Log", 64),
        quotaReserved = true,
    }
    state.phase = "working"
    if state.spokeStart ~= true then
        state.spokeStart = true
        speak(actor, "work.fell.start", nil, order.id, context.runtime)
    end
    return true, "production_chop_started"
end

-- ---------------------------------------------------------------------------
-- Saw planks
-- ---------------------------------------------------------------------------

local function plankKeys(inventory)
    local keys = {}
    for _, item in ipairs(U().inventoryItems(inventory, math.huge)) do
        if U().itemType(item) == "Base.Plank" then keys[itemKey(item)] = true end
    end
    return keys
end

local function withdrawLog(actor, order, state)
    if state.job and state.job.target.yardUnstack and SC.LogYard then
        local yard = SC.LogYard.source(actor, order.sourceZoneId, state.job)
        local taken, reason, item, terminal = SC.LogYard.takeOne(actor, yard, state.job)
        if taken and item and reason == "log_yard_log_taken" then
            if not markCargo(item, order.id) then return false, "production_marker_failed" end
            return true, "production_log_taken"
        end
        if terminal then return blockOrder(order, reason) end
        return taken, reason
    end
    if not SC.BaseWork or type(SC.BaseWork.withdrawFromStorage) ~= "function" then
        return blockOrder(order, "base_work_unavailable")
    end
    local storage = storageById(order.sourceStorageId)
    if storage and not SC.BaseLife.withdrawable(storage) then
        return blockOrder(order, "production_source_invalid")
    end
    local container = storage and SC.BaseLife.resolveContainer(storage) or nil
    if storage and not container and not order.sourceZoneId then
        return blockOrder(order, "production_source_unloaded")
    end
    local log = state.pendingLog
    if log and (not container or U().inventoryContains(container, log) ~= true) then
        log, state.pendingLog = nil, nil
    end
    if not log and container then
        for _, item in ipairs(storageItemSlice(container)) do
            if U().itemType(item) == "Base.Log" and not protectedItem(item, actor)
                and sourceItemAvailable(storage, "Base.Log") then
                log = item
                break
            end
        end
        if log then state.pendingLog = log end
    end
    if not log and order.sourceZoneId and SC.LogYard then
        local yard = SC.LogYard.source(actor, order.sourceZoneId, state.job)
        if yard then
            state.phase = "withdrawing"
            local taken, reason, item, terminal = SC.LogYard.takeOne(actor, yard, state.job)
            if taken == true and reason == "log_yard_log_taken" then
                if not markCargo(item, order.id) then return false, "production_marker_failed" end
                return true, "production_log_taken"
            end
            if terminal or reason == "worker_overloaded" then return blockOrder(order, reason) end
            return taken, reason or "production_log_yard_unavailable"
        end
    end
    if not log then return blockOrder(order, "no_logs_in_storage") end
    local weight, capacity = U().inventoryLoad(actor)
    local projected = (tonumber(weight) or 0) + (tonumber(U().itemWeight(log)) or 0)
    if (tonumber(capacity) or 0) <= 0 or projected / capacity > 0.85 then
        return blockOrder(order, "worker_overloaded")
    end
    state.phase = "withdrawing"
    local ok, reason = SC.BaseWork.withdrawFromStorage(actor, state, storage, container, log)
    if ok == true and reason == "base_supply_taken" then
        state.pendingLog = nil
        if not markCargo(log, order.id) then return false, "production_marker_failed" end
        return true, "production_log_taken"
    end
    if ok ~= true then
        state.pendingLog = nil
        return false, reason or "production_log_withdrawal_failed"
    end
    return true, reason
end

local function sawFailure(order, state, reason)
    state.sawFailures = (state.sawFailures or 0) + 1
    if state.sawFailures >= (validNumber(U().config("productionCandidateMaxAttempts"))
        or SC.Config.defaults.productionCandidateMaxAttempts) then
        state.sawFailures = 0
        return blockOrder(order, reason)
    end
    return false, reason
end

-- Reconcile the vanilla recipe's committed inventory effect exactly once. The
-- actor ModData receipt survives interruption/save and carries the pre-action
-- plank identities, while production cargo markers make an already-adopted
-- result idempotent.
local function reconcileSaw(actor, order, work)
    local inventory = U().inventory(actor)
    if inventory == nil then return false, "saw_inventory_unavailable", true end
    local logGone
    if work.log ~= nil then
        logGone = U().containerContainsIdentity(inventory, work.log, 4096) == false
    else
        logGone = markedCargo(inventory, order.id, "Base.Log") == nil
    end
    local before = type(work.before) == "table" and work.before or nil
    if before == nil and type(work.beforeIds) == "string" then
        before = {}
        for key in string.gmatch(work.beforeIds, "|([^|]+)") do before[key] = true end
    end
    local created, attributed = {}, 0
    for _, item in ipairs(U().inventoryItems(inventory, math.huge)) do
        if U().itemType(item) == "Base.Plank" then
            if cargoOrder(item) == order.id then attributed = attributed + 1
            elseif cargoOrder(item) == nil and (before == nil or not before[itemKey(item)]) then
                created[#created + 1] = item
            end
        end
    end
    if not logGone then return false, "saw_not_committed", false end
    if before == nil then return false, "saw_baseline_unresolved", true end
    if #created == 0 and attributed == 0 then return false, "saw_incomplete", true end
    for _, item in ipairs(created) do
        if not markCargo(item, order.id) then return false, "production_marker_failed", true end
    end
    if #created > 0 then
        metrics.planksMade = metrics.planksMade + #created
        SC.BaseLife.noteProductionCounter("planksMade", #created)
        if SC.Diary and type(SC.Diary.noteWork) == "function" then
            pcall(SC.Diary.noteWork, actor, "planks", #created)
        end
    end
    clearSawReceipt(actor, order.id)
    return true, "production_planks_made", true
end

local function pollSaw(actor, order, state, context)
    local work = state.work
    if workActive(actor, "saw_logs") then
        if actionTimedOut(state) then
            local cancelled, cancelReason = cancelWork(actor, "production_saw_timeout")
            if cancelled ~= true then return false, cancelReason or "saw_cancel_failed" end
            state.work = nil
            clearSawReceipt(actor, order.id)
            return blockOrder(order, "saw_timeout")
        end
        return true, "production_sawing"
    end
    local finished, finishReason = finishWork(actor)
    if finished ~= true then return false, finishReason or "saw_finish_failed" end
    if work.saw and not notBroken(work.saw) then
        speak(actor, "work.tool.broken", { U().itemPhrase(work.saw, true) },
            "broken:" .. tostring(work.startedAt), context.runtime)
    end
    local reconciled, reason = reconcileSaw(actor, order, work)
    if reconciled ~= true then
        if reason == "saw_not_committed" then
            -- finishWork proved the native action ended and the exact marked
            -- log proves it did not commit. Retire this dead attempt so Retry
            -- can create a replacement instead of polling it forever.
            state.work = nil
            state.sawRetryAt = now() + (validNumber(U().config("productionRetryBaseMs"))
                or SC.Config.defaults.productionRetryBaseMs)
            clearSawReceipt(actor, order.id)
        end
        return sawFailure(order, state, reason == "saw_not_committed" and "saw_incomplete" or reason)
    end
    state.work = nil
    state.sawRetryAt = nil
    state.sawFailures = 0
    return true, reason
end

local function updateSaw(actor, order, state, context)
    if state.work and state.work.kind == "saw_logs" then
        return pollSaw(actor, order, state, context)
    end
    local inventory = U().inventory(actor)
    local plank = markedCargo(inventory, order.id, "Base.Plank")
    if plank then return depositCargo(actor, order, state, plank, context.runtime) end
    local receipt = sawReceiptFor(actor, order.id)
    if receipt then
        local log = markedCargo(inventory, order.id, "Base.Log")
        if workActive(actor, "saw_logs") then
            state.work = {
                kind = "saw_logs", log = log, saw = findInventoryTool(actor, "saw"),
                beforeCount = receipt.beforeCount, beforeIds = receipt.beforeIds,
                startedAt = tonumber(receipt.startedAt) or now(),
            }
            return pollSaw(actor, order, state, context)
        end
        if log ~= nil then
            -- The saved action never committed; the marked input remains the
            -- exact retry candidate and no output attribution is necessary.
            clearSawReceipt(actor, order.id)
        else
            local recovered, recoveryReason = reconcileSaw(actor, order, {
                beforeCount = receipt.beforeCount, beforeIds = receipt.beforeIds,
                log = nil, startedAt = receipt.startedAt,
            })
            if recovered == true then return true, recoveryReason end
            return sawFailure(order, state, recoveryReason)
        end
    end
    if order.completed >= order.requested then
        local leftover = markedCargo(inventory, order.id, "Base.Log")
        if leftover then clearCargo(leftover, order.id) end
        return completeOrder(order, "planks_delivered")
    end
    local log = markedCargo(inventory, order.id, "Base.Log")
    if not log then
        -- Bring the saw first. Otherwise a worker who is just under the carry
        -- threshold can withdraw a log and only then discover the saw makes
        -- the native action impossible.
        local saw, toolStatus, toolReason = findInventoryTool(actor, "saw", state)
        if toolStatus == "pending" then return true, toolReason end
        if toolStatus == "failed" then return false, toolReason, true end
        if not saw then return fetchTool(actor, order, state, "saw") end
        return withdrawLog(actor, order, state)
    end
    if state.sawRetryAt and now() < state.sawRetryAt then
        return true, "production_saw_retry_wait"
    end
    state.sawRetryAt = nil
    local saw, toolStatus, toolReason = findInventoryTool(actor, "saw", state)
    if toolStatus == "pending" then return true, toolReason end
    if toolStatus == "failed" then return false, toolReason, true end
    if not saw then return fetchTool(actor, order, state, "saw") end
    local _, capacity, ratio = U().inventoryLoad(actor)
    if (tonumber(capacity) or 0) > 0 and (tonumber(ratio) or 0) > 0.85 then
        return blockOrder(order, "worker_overloaded")
    end
    local before = plankKeys(inventory)
    if not writeSawReceipt(actor, order, log, before) then
        return false, "production_saw_receipt_failed"
    end
    state.phase = "working"
    local accepted, reason = U().move(actor, "walk", { action = "saw_logs", log = log, saw = saw })
    if accepted ~= true and transientRejection(reason) then
        clearSawReceipt(actor, order.id)
        return true, reason
    end
    if accepted ~= true or not workActive(actor, "saw_logs") then
        clearSawReceipt(actor, order.id)
        return sawFailure(order, state, reason or "saw_rejected")
    end
    state.work = { kind = "saw_logs", log = log, saw = saw, before = before, startedAt = now() }
    return true, "production_sawing"
end

-- ---------------------------------------------------------------------------
-- Graves
-- ---------------------------------------------------------------------------

local function naturalFloor(square)
    local floor, ok = invoke(square, "getFloor")
    if not ok or floor == nil then return false end
    local name, nameOk = invoke(floor, "getTextureName")
    name = nameOk and tostring(name or "") or ""
    return string.sub(name, 1, 23) == "floors_exterior_natural"
        or string.sub(name, 1, 17) == "blends_natural_01"
end

local function inRoom(square)
    local value, ok = invoke(square, "isInARoom")
    return ok and value == true
end

local function graveObjects(square)
    local result = {}
    U().squareSpecialObjects(square, function(object)
        local name, ok = invoke(object, "getName")
        if ok and name == "EmptyGraves" then result[#result + 1] = object end
    end, 16)
    return result
end

local function graveCapacity(object)
    if type(ISEmptyGraves) == "table" and type(ISEmptyGraves.getMaxCorpses) == "function" then
        local ok, value = pcall(ISEmptyGraves.getMaxCorpses, object)
        if ok and tonumber(value) then return tonumber(value) end
    end
    return 5
end

local function graveInfo(object)
    local data = U().modData(object) or {}
    local x, y, z = U().position(U().squareOf(object))
    if x == nil then return nil end
    local north, northOk = invoke(object, "getNorth")
    local fallenName = data[Production.FALLEN_NAME]
    local fallenDisplayName = data[Production.FALLEN_DISPLAY_NAME]
    fallenName = type(fallenName) == "string" and fallenName or nil
    return {
        object = object, x = x, y = y, z = z or 0,
        corpses = tonumber(data.corpses) or 0, filled = data.filled == true,
        spriteType = data.spriteType, north = northOk and north == true,
        key = "grave:" .. pointKey(x, y, z or 0),
        fallenName = fallenName,
        fallenDisplayName = type(fallenDisplayName) == "string"
            and fallenDisplayName or fallenName,
    }
end

local function primaryGraveAt(point)
    local square = point and U().gridSquare(point.x, point.y, point.z) or nil
    if not square then return nil end
    for _, object in ipairs(graveObjects(square)) do
        local info = graveInfo(object)
        if info and info.spriteType == "sprite1" then return info end
    end
    return nil
end

-- A fallen companion's grave belongs to them alone: never open for others.
local function graveOpen(info)
    return info ~= nil and not info.filled and info.fallenName == nil
        and info.corpses < graveCapacity(info.object)
end

local function gravePartner(info)
    if info.north then return info.x, info.y - 1 end
    return info.x - 1, info.y
end

local burialBodyNear
local burialBodyCandidate

local function graveSiteInspector(zone, bodyAnchor)
    return function(square, x, y, z)
        if tonumber(z) ~= 0 or x - 1 < zone.x1 then return nil end
        local partner = U().gridSquare(x - 1, y, z)
        if not partner then return nil end
        if inRoom(square) or inRoom(partner) then return nil end
        if not naturalFloor(square) or not naturalFloor(partner) then return nil end
        if #graveObjects(square) > 0 or #graveObjects(partner) > 0 then return nil end
        if not U().isSquareFree(square) or not U().isSquareFree(partner) then return nil end
        if bodyAnchor then
            local radius = math.max(0, math.floor((validNumber(U().config("productionBurialBodyRadius"))
                or SC.Config.defaults.productionBurialBodyRadius)))
            if bodyAnchor.z ~= z or bodyAnchor.x < x - 1 - radius
                or bodyAnchor.x > x + radius or bodyAnchor.y < y - radius
                or bodyAnchor.y > y + radius then return nil end
        end
        return { key = "grave-site:" .. pointKey(x, y, z), x = x, y = y, z = z }
    end
end

local function pollDig(actor, order, state, context)
    local work = state.work
    if workActive(actor, "dig_grave") then
        if work.bodyKey then claim(work.bodyKey, order.id, context.actorId) end
        if actionTimedOut(state) then
            local cancelled, cancelReason = cancelWork(actor, "production_dig_timeout")
            if cancelled ~= true then return false, cancelReason or "dig_cancel_failed" end
            state.work, state.digTarget = nil, nil
            releaseClaim(work.key, context.actorId)
            releaseClaim(work.bodyKey, context.actorId)
            state.burialDigBody = nil
            noteCandidateFailure(order, "grave-site", work.key, "dig_timeout")
            scheduleToolReturn(state, "diggrave")
            return false, "dig_timeout"
        end
        return true, "production_digging"
    end
    local finished, finishReason = finishWork(actor)
    if finished ~= true then return false, finishReason or "dig_finish_failed" end
    state.work, state.digTarget = nil, nil
    releaseClaim(work.key, context.actorId)
    releaseClaim(work.bodyKey, context.actorId)
    state.burialDigBody = nil
    scheduleToolReturn(state, "diggrave")
    local square = U().gridSquare(work.x, work.y, work.z)
    local partner = U().gridSquare(work.x - 1, work.y, work.z)
    if not square or not partner or #graveObjects(square) == 0 or #graveObjects(partner) == 0 then
        noteCandidateFailure(order, "grave-site", work.key, "dig_incomplete")
        return false, "dig_incomplete"
    end
    metrics.gravesDug = metrics.gravesDug + 1
    SC.BaseLife.noteProductionCounter("gravesDug", 1)
    SC.BaseLife.noteProductionGrave(order.id, { x = work.x, y = work.y, z = work.z })
    speak(actor, "burial.dig.done", nil, work.key, context.runtime)
    resetScan(order, "grave-site")
    resetScan(order, "grave")
    resetScan(order, "burial-body")
    if work.forBurial ~= true then
        SC.BaseLife.recordProductionProgress(order.id, 1)
        if order.completed >= order.requested then
            if state.toolReturn then
                state.toolReturn.completion = "graves_dug"
                return true, "production_tool_return_pending"
            end
            return completeOrder(order, "graves_dug")
        end
    end
    return true, "production_grave_dug"
end

local function digNext(actor, order, state, context, forBurial)
    local shovel, toolStatus, toolReason = findInventoryTool(actor, "diggrave", state)
    if toolStatus == "pending" then return true, toolReason end
    if toolStatus == "failed" then return false, toolReason, true end
    if not shovel then return fetchTool(actor, order, state, "diggrave") end
    local zone = zoneFor(order)
    if not zone then return blockOrder(order, "invalid_production_zone") end
    local bodyAnchor = forBurial == true and state.burialDigBody or nil
    if bodyAnchor then
        local present = false
        U().squareStaticMovingObjects(bodyAnchor.square, function(object)
            if object == bodyAnchor.body then present = true end
        end, 16)
        if not present then
            releaseClaim(bodyAnchor.key, context.actorId)
            state.burialDigBody, bodyAnchor = nil, nil
        else claim(bodyAnchor.key, order.id, context.actorId) end
    end
    if forBurial == true and not bodyAnchor then
        local candidate, reason, terminal = nextZoneCandidate(order, "burial-body", zone,
            function(square, x, y, z)
                return burialBodyCandidate and burialBodyCandidate(square, x, y, z,
                    order, actor) or nil
            end, context.actorId, false)
        if not candidate then
            if terminal then return blockOrder(order, "no_bodies_in_burial_area") end
            return true, reason
        end
        claim(candidate.key, order.id, context.actorId)
        state.burialDigBody, bodyAnchor = candidate, candidate
    end
    local target = state.digTarget
    if not target then
        state.phase = "seeking"
        local candidate, reason, terminal = nextZoneCandidate(order, "grave-site", zone,
            graveSiteInspector(zone, bodyAnchor), context.actorId, false)
        if not candidate then
            if terminal then
                releaseClaim(bodyAnchor and bodyAnchor.key, context.actorId)
                state.burialDigBody = nil
                return blockOrder(order, forBurial == true and "no_grave_site_near_body" or reason)
            end
            return true, reason
        end
        claim(candidate.key, order.id, context.actorId)
        state.digTarget, target = candidate, candidate
    end
    claim(target.key, order.id, context.actorId)
    local square = U().gridSquare(target.x, target.y, target.z)
    if not square then
        releaseClaim(target.key, context.actorId)
        releaseClaim(bodyAnchor and bodyAnchor.key, context.actorId)
        state.digTarget, state.burialDigBody = nil, nil
        return false, "production_target_unloaded"
    end
    state.phase = "approaching"
    -- Never stand on either half of the grave being dug: the vanilla site
    -- check rejects an occupied square.
    local approach, approachReason = approachSquare(actor, square, "move_to_production_grave", {
        { x = target.x, y = target.y, z = target.z }, { x = target.x - 1, y = target.y, z = target.z },
    }, Disposal.reach(order, zone))
    if approach == "failed" then
        noteCandidateFailure(order, "grave-site", target.key, approachReason)
        releaseClaim(target.key, context.actorId)
        state.digTarget = nil
        scheduleToolReturn(state, "diggrave")
        return false, approachReason
    end
    if approach ~= "arrived" then return true, approachReason end
    local accepted, reason = U().move(actor, "walk", {
        action = "dig_grave", square = square, tool = shovel, north = false, targetSquare = square,
    })
    if accepted ~= true and transientRejection(reason) then return true, reason end
    if accepted ~= true or not workActive(actor, "dig_grave") then
        noteCandidateFailure(order, "grave-site", target.key, reason)
        releaseClaim(target.key, context.actorId)
        state.digTarget = nil
        scheduleToolReturn(state, "diggrave")
        return false, reason or "production_dig_rejected"
    end
    state.work = {
        kind = "dig_grave", x = target.x, y = target.y, z = target.z, key = target.key,
        -- "capacity" digs ahead of a body collection: the grave is never
        -- counted as order progress, exactly like a grave dug for a burial.
        startedAt = now(), forBurial = forBurial == true or forBurial == "capacity",
        bodyKey = bodyAnchor and bodyAnchor.key or nil,
    }
    state.phase = "digging"
    speak(actor, Disposal.contextVoice("burial.dig.start"), nil, target.key, context.runtime, "burial.dig.start")
    return true, "production_digging"
end

local function updateDig(actor, order, state, context)
    if state.work and state.work.kind == "dig_grave" then
        return pollDig(actor, order, state, context)
    end
    if order.completed >= order.requested then return completeOrder(order, "graves_dug") end
    return digNext(actor, order, state, context, false)
end

-- ---------------------------------------------------------------------------
-- Bury the dead
-- ---------------------------------------------------------------------------

local function bodyKey(body)
    return "body:" .. tostring(body)
end

local function commitBurialOutcome(orderId, key)
    local outcome = tostring(orderId) .. ":" .. tostring(key)
    if burialOutcomes[outcome] then return false end
    burialOutcomes[outcome] = true
    burialOutcomeOrder[#burialOutcomeOrder + 1] = outcome
    while #burialOutcomeOrder > 256 do
        burialOutcomes[table.remove(burialOutcomeOrder, 1)] = nil
    end
    return true
end

local function bodyPlayerNumber(actor)
    local number, ok = invoke(actor, "getPlayerNum")
    return ok and tonumber(number) or nil
end

-- Everything a body carries, bags included. Burial and burning are
-- irreversible, so an incomplete look is never treated as "nothing there":
-- the scan reports "pending" and the body waits for a later pass.
-- Returns "clear", a blocking reason, or "pending".
local function bodyContentsStatus(body, actor)
    local container = invoke(body, "getContainer")
    if container == nil then return "clear", 0 end
    local budget = math.max(16, math.floor(U().config("productionDisposalScanBudget")))
    local blocked, count = nil, 0
    local complete = true
    local function inspect(item)
        count = count + 1
        -- A private diary is never buried or burned by automation, wherever
        -- it sits: the body waits until the book is recovered.
        if SC.DiaryItem and type(SC.DiaryItem.hasPayload) == "function"
            and SC.DiaryItem.hasPayload(item) then
            blocked = "carries_diary"
            return true
        end
        if SC.PersonalItems and type(SC.PersonalItems.personalRecord) == "function"
            and SC.PersonalItems.personalRecord(item) ~= nil then
            blocked = "carries_personal_item"
            return true
        end
        if SC.WorkTransport and type(SC.WorkTransport.foreignProtected) == "function" then
            local protected, reason = SC.WorkTransport.foreignProtected(item, actor)
            if protected and reason ~= "favorite_item" then
                blocked = "protected_items"
                return true
            end
        end
        return false
    end
    if SC.PersonalItems and type(SC.PersonalItems.walkContainer) == "function" then
        local _, scanned = SC.PersonalItems.walkContainer(container, function(item)
            if inspect(item) then return false end
        end, { budget = budget })
        complete = scanned
    else
        for _, item in ipairs(U().inventoryItems(container, budget)) do
            if inspect(item) then break end
        end
        complete = false
    end
    if blocked then return blocked, count end
    if not complete then return "pending", count end
    return "clear", count
end

local function bodyEligible(body, order, actor, recoverBelongings)
    if not U().instanceOf(body, "IsoDeadBody") then return false end
    local fake, fakeOk = invoke(body, "isFakeDead")
    if fakeOk and fake == true then return false, "fake_dead" end
    local animal, animalOk = invoke(body, "isAnimal")
    if animalOk and animal == true then return false, "animal" end
    local status, count = bodyContentsStatus(body, actor)
    if count > 0 and not recoverBelongings
        and (type(order.settings) ~= "table" or order.settings.withBelongings ~= true) then
        return false, "carries_items"
    end
    if status == "pending" then return false, "belongings_scan_incomplete" end
    if status ~= "clear" then return false, status end
    return true
end

-- Re-checked immediately before an irreversible action, because the body's
-- contents can change between selection and the burial or the lit pyre.
local function disposalStillPermitted(body, order, actor)
    local eligible, reason = bodyEligible(body, order, actor)
    return eligible == true, reason
end

burialBodyCandidate = function(square, x, y, z, order, actor)
    local found
    U().squareStaticMovingObjects(square, function(object)
        if found then return end
        local eligible = bodyEligible(object, order, actor)
        if eligible then
            found = {
                key = bodyKey(object), body = object, square = square,
                x = x, y = y, z = z,
            }
        end
    end, 16)
    return found
end

burialBodyNear = function(order, grave, actor, id)
    local zone = zoneFor(order)
    if not zone then return nil, nil, "invalid_production_zone" end
    local radius = math.max(0, math.floor((validNumber(U().config("productionBurialBodyRadius"))
        or SC.Config.defaults.productionBurialBodyRadius)))
    local px, py = gravePartner(grave)
    local carrying, claimed = 0, 0
    for y = math.min(grave.y, py) - radius, math.max(grave.y, py) + radius do
        for x = math.min(grave.x, px) - radius, math.max(grave.x, px) + radius do
            if x >= zone.x1 and x <= zone.x2 and y >= zone.y1 and y <= zone.y2 then
                local square = U().gridSquare(x, y, grave.z)
                if square then
                    local found
                    U().squareStaticMovingObjects(square, function(object)
                        if found then return end
                        local key = bodyKey(object)
                        local cooling = onCooldown(order, "body", key)
                        if not cooling then
                            local eligible, why = bodyEligible(object, order, actor)
                            if eligible and claimActive(key, id) then claimed = claimed + 1
                            elseif eligible then found = object
                            elseif why == "carries_items" then carrying = carrying + 1 end
                        end
                    end, 16)
                    if found then return found, square end
                end
            end
        end
    end
    if carrying > 0 then return nil, nil, "bodies_carry_items:" .. tostring(carrying) end
    if claimed > 0 then return nil, nil, "burial_targets_claimed" end
    return nil, nil, "no_bodies_near_grave"
end

-- ISBuryCorpse removes the body whose lastPlayerGrabbed matches the burier.
-- Vanilla writes that value when a player drags a body; companions bury a
-- body already lying at the graveside, so write it for exactly one body.
local function tagBody(body, square, actor)
    local number = bodyPlayerNumber(actor)
    if number == nil then return false end
    U().squareStaticMovingObjects(square, function(other)
        if other ~= body then
            local data = U().modData(other)
            if type(data) == "table" and tonumber(data.lastPlayerGrabbed) == number then
                data.lastPlayerGrabbed = nil
            end
        end
    end, 16)
    local data = U().modData(body)
    if type(data) ~= "table" then return false end
    data.lastPlayerGrabbed = number
    return tonumber(data.lastPlayerGrabbed) == number
end

local function untagBody(body, actor)
    local data = body and U().modData(body) or nil
    local number = bodyPlayerNumber(actor)
    if type(data) == "table" and number ~= nil and tonumber(data.lastPlayerGrabbed) == number then
        data.lastPlayerGrabbed = nil
    end
end

local function headSquare(grave)
    local candidates = grave.north
        and { { grave.x, grave.y + 1 }, { grave.x, grave.y - 2 } }
        or { { grave.x + 1, grave.y }, { grave.x - 2, grave.y } }
    for _, point in ipairs(candidates) do
        local square = U().gridSquare(point[1], point[2], grave.z)
        if square and U().isSquareFree(square) and #graveObjects(square) == 0 then
            return { x = point[1], y = point[2], z = grave.z }
        end
    end
    return nil
end

local function placeMarker(order, grave)
    -- A fallen companion's grave always gets a cross, whatever the order says.
    local fallen = type(grave) == "table" and grave.fallenName ~= nil
    if not fallen and (type(order.settings) ~= "table" or order.settings.marker ~= "wood") then
        return false
    end
    if not SC.BaseWork or type(SC.BaseWork.recipeForKind) ~= "function"
        or type(SC.BaseWork.recipeInfo) ~= "function" then return false end
    local recipeId = SC.BaseWork.recipeForKind("grave_marker")
    if not recipeId or not SC.BaseWork.recipeInfo(recipeId) then
        SC.BaseLife.noteHistory("grave_marker_unavailable", { orderId = order.id })
        return false
    end
    local head = headSquare(grave)
    if not head then
        SC.BaseLife.noteHistory("grave_marker_no_space", { orderId = order.id })
        return false
    end
    local ok = SC.BaseLife.enqueueJob({
        type = "build", priority = 2, recipeId = recipeId, face = 1, target = head,
        fallenName = fallen and grave.fallenName or nil,
        fallenDisplayName = fallen and (grave.fallenDisplayName or grave.fallenName) or nil,
    })
    return ok == true
end

local function pollFill(actor, order, state, context)
    local work = state.work
    if workActive(actor, "fill_grave") then
        claim(work.graveKey, order.id, context.actorId)
        if actionTimedOut(state) then
            local cancelled, cancelReason = cancelWork(actor, "production_fill_timeout")
            if cancelled ~= true then return false, cancelReason or "fill_cancel_failed" end
            state.work = nil
            releaseClaim(work.graveKey, context.actorId)
            scheduleToolReturn(state, "diggrave")
            return blockOrder(order, "fill_timeout")
        end
        return true, "production_filling"
    end
    local finished, finishReason = finishWork(actor)
    if finished ~= true then return false, finishReason or "fill_finish_failed" end
    state.work = nil
    releaseClaim(work.graveKey, context.actorId)
    scheduleToolReturn(state, "diggrave")
    local info = primaryGraveAt(work.grave)
    if not info or not info.filled then
        state.fillFailures = (state.fillFailures or 0) + 1
        if state.fillFailures >= (validNumber(U().config("productionCandidateMaxAttempts"))
            or SC.Config.defaults.productionCandidateMaxAttempts) then
            state.fillFailures = 0
            return blockOrder(order, "fill_unverified")
        end
        return false, "fill_unverified"
    end
    state.fillFailures = 0
    metrics.gravesClosed = metrics.gravesClosed + 1
    SC.BaseLife.noteProductionCounter("gravesClosed", 1)
    SC.BaseLife.forgetProductionGrave(order.id, work.grave)
    if ceremony(actor, info, context.runtime) then state.pendingSalute = true end
    placeMarker(order, info)
    if SC.LifeEvents and SC.LifeEvents.observed then
        SC.LifeEvents.observed("burial",actor,{participants={context.actorId},outcome="grave_closed",
            targetName=info.fallenDisplayName or info.fallenName,count=info.corpses})
    end
    return true, "production_grave_closed"
end

local function fillGrave(actor, order, state, grave, context)
    if claimActive(grave.key, context.actorId) then return true, "production_grave_claimed" end
    claim(grave.key, order.id, context.actorId)
    local shovel, toolStatus, toolReason = findInventoryTool(actor, "diggrave", state)
    if toolStatus == "pending" then return true, toolReason end
    if toolStatus == "failed" then return false, toolReason, true end
    if not shovel then
        local handled, reason, terminal = fetchTool(actor, order, state, "diggrave")
        if terminal == true or handled ~= true then releaseClaim(grave.key, context.actorId) end
        return handled, reason, terminal
    end
    local square = U().gridSquare(grave.x, grave.y, grave.z)
    if not square then
        releaseClaim(grave.key, context.actorId)
        return false, "production_target_unloaded"
    end
    state.phase = "approaching"
    local approach, approachReason = approachSquare(actor, square, "move_to_production_grave",
        nil, Disposal.reach(order, zoneFor(order)))
    if approach == "failed" then
        releaseClaim(grave.key, context.actorId)
        scheduleToolReturn(state, "diggrave")
        return blockOrder(order, approachReason)
    end
    if approach ~= "arrived" then return true, approachReason end
    local accepted, reason = U().move(actor, "walk", {
        action = "fill_grave", grave = grave.object, tool = shovel, targetSquare = square,
    })
    if accepted ~= true and transientRejection(reason) then return true, reason end
    if accepted ~= true or not workActive(actor, "fill_grave") then
        releaseClaim(grave.key, context.actorId)
        scheduleToolReturn(state, "diggrave")
        state.fillFailures = (state.fillFailures or 0) + 1
        if state.fillFailures >= (validNumber(U().config("productionCandidateMaxAttempts"))
            or SC.Config.defaults.productionCandidateMaxAttempts) then
            state.fillFailures = 0
            return blockOrder(order, reason or "fill_rejected")
        end
        return false, reason or "fill_rejected"
    end
    state.work = {
        kind = "fill_grave", startedAt = now(),
        grave = { x = grave.x, y = grave.y, z = grave.z },
        graveKey = grave.key,
    }
    state.phase = "filling"
    return true, "production_filling"
end

local function pollBury(actor, order, state, context)
    local work = state.work
    if workActive(actor, "bury_body") then
        claim(work.key, order.id, context.actorId)
        claim(work.graveKey, order.id, context.actorId)
        if actionTimedOut(state) then
            local cancelled, cancelReason = cancelWork(actor, "production_bury_timeout")
            if cancelled ~= true then return false, cancelReason or "bury_cancel_failed" end
            untagBody(work.body, actor)
            state.work = nil
            releaseClaim(work.key, context.actorId)
            releaseClaim(work.graveKey, context.actorId)
            noteCandidateFailure(order, "body", work.key, "bury_timeout")
            return false, "bury_timeout"
        end
        return true, "production_burying"
    end
    local finished, finishReason = finishWork(actor)
    if finished ~= true then return false, finishReason or "bury_finish_failed" end
    state.work = nil
    local stillThere = false
    U().squareStaticMovingObjects(work.bodySquare, function(object)
        if object == work.body then stillThere = true end
    end, 16)
    local info = primaryGraveAt(work.grave)
    local corpses = info and info.corpses or work.corpsesBefore
    if stillThere or corpses <= work.corpsesBefore then
        if stillThere then
            untagBody(work.body, actor)
            if work.haulTag then Disposal.clearTag(work.body) end
        end
        releaseClaim(work.key, context.actorId)
        releaseClaim(work.graveKey, context.actorId)
        noteCandidateFailure(order, "body", work.key, "burial_unverified")
        return false, "burial_unverified"
    end
    local outcomeKey = tostring(order.id) .. ":" .. tostring(work.key)
    if burialOutcomes[outcomeKey] then
        releaseClaim(work.key, context.actorId)
        releaseClaim(work.graveKey, context.actorId)
        return true, "production_body_already_credited"
    end
    local progressed, progressReason = SC.BaseLife.recordProductionProgress(order.id, 1)
    if progressed ~= true then
        releaseClaim(work.key, context.actorId)
        releaseClaim(work.graveKey, context.actorId)
        return false, progressReason or "burial_progress_failed"
    end
    commitBurialOutcome(order.id, work.key)
    metrics.bodiesBuried = metrics.bodiesBuried + 1
    SC.BaseLife.noteProductionCounter("bodiesBuried", 1)
    if order.operation == "collect_bodies" then
        SC.BaseLife.noteProductionCounter("bodiesCollected", 1)
    end
    if info then SC.BaseLife.noteProductionGrave(order.id, { x = info.x, y = info.y, z = info.z }) end
    if work.fallen and info then Disposal.markFallenGrave(info, work.fallen) end
    if SC.Diary and type(SC.Diary.noteWork) == "function" then
        if type(work.fallen) == "table" then
            pcall(SC.Diary.noteFallenBurial, actor, work.fallen.name, work.fallen.subjectId)
        else
            pcall(SC.Diary.noteWork, actor, "buried", 1)
        end
    end
    releaseClaim(work.key, context.actorId)
    releaseClaim(work.graveKey, context.actorId)
    if not work.fallen then speak(actor, "burial.lower", nil, work.key, context.runtime) end
    return true, "production_body_buried"
end

-- Inspect at most one remembered grave plus the ordinary square-budgeted zone
-- slice per update. A no-body result advances this pass instead of pinning the
-- order forever to the first open grave.
local function burialPairFor(order, state, context, actor)
    local search = state.burialSearch
    if type(search) ~= "table" then
        search = { checked = {}, carrying = 0, busy = false }
        state.burialSearch = search
    end
    local function inspect(info)
        if not graveOpen(info) or search.checked[info.key] then return nil end
        search.checked[info.key] = true
        if claimActive(info.key, context.actorId) then
            search.busy = true
            return nil, "production_grave_claimed"
        end
        local body, square, reason = burialBodyNear(order, info, actor, context.actorId)
        if body then return info, body, square end
        local count = tonumber(string.match(tostring(reason or ""), "^bodies_carry_items:(%d+)$"))
        if count then search.carrying = search.carrying + count end
        if reason == "burial_targets_claimed" then search.busy = true end
        return nil, reason
    end
    for _, point in ipairs(order.graves or {}) do
        local info = primaryGraveAt(point)
        if graveOpen(info) and not search.checked[info.key] then
            local grave, body, square = inspect(info)
            if grave then
                state.burialSearch = nil
                return grave, body, square, "production_candidate_found", false
            end
            return nil, nil, nil, "production_burial_pair_pending", false
        end
    end
    local zone = zoneFor(order)
    if not zone then
        state.burialSearch = nil
        return nil, nil, nil, "invalid_production_zone", true
    end
    local grave, reason, terminal = nextZoneCandidate(order, "grave", zone, function(square)
        for _, object in ipairs(graveObjects(square)) do
            local info = graveInfo(object)
            if info and info.spriteType == "sprite1" and graveOpen(info)
                and not search.checked[info.key] then
                if claimActive(info.key, context.actorId) then
                    search.checked[info.key], search.busy = true, true
                else return info end
            end
        end
        return nil
    end, context.actorId, true)
    if grave then
        SC.BaseLife.noteProductionGrave(order.id, { x = grave.x, y = grave.y, z = grave.z })
        local viable, body, square = inspect(grave)
        if viable then
            state.burialSearch = nil
            return viable, body, square, reason, false
        end
        return nil, nil, nil, "production_burial_pair_pending", false
    end
    if terminal then
        state.burialSearch = nil
        if search.busy then return nil, nil, nil, "production_burial_targets_claimed", false end
        if search.carrying > 0 then
            return nil, nil, nil, "bodies_carry_items:" .. tostring(search.carrying), true
        end
        return nil, nil, nil, "no_bodies_near_open_grave", true
    end
    return nil, nil, nil, reason or "production_scan_pending", false
end

local function updateBury(actor, order, state, context)
    local work = state.work
    if work and work.kind == "bury_body" then return pollBury(actor, order, state, context) end
    if work and work.kind == "fill_grave" then return pollFill(actor, order, state, context) end
    if work and work.kind == "dig_grave" then return pollDig(actor, order, state, context) end
    local settings = type(order.settings) == "table" and order.settings or {}
    -- Close any grave this order filled to capacity before taking more work.
    for _, point in ipairs(order.graves or {}) do
        local info = primaryGraveAt(point)
        if info and not info.filled and info.corpses >= graveCapacity(info.object) then
            return fillGrave(actor, order, state, info, context)
        end
    end
    if order.completed >= order.requested then
        if settings.closeWhenDone == true then
            for _, point in ipairs(order.graves or {}) do
                local info = primaryGraveAt(point)
                if info and not info.filled and info.corpses > 0 then
                    return fillGrave(actor, order, state, info, context)
                end
            end
        end
        return completeOrder(order, "bodies_buried")
    end
    local target = state.buryTarget
    if target then
        local info = primaryGraveAt(target.grave)
        local stillThere = false
        U().squareStaticMovingObjects(target.bodySquare, function(object)
            if object == target.body then stillThere = true end
        end, 16)
        if not graveOpen(info) or not stillThere then
            releaseClaim(target.key, context.actorId)
            releaseClaim(target.graveKey, context.actorId)
            state.buryTarget, target = nil, nil
        else
            target.graveInfo = info
            claim(target.key, order.id, context.actorId)
            claim(target.graveKey, order.id, context.actorId)
        end
    end
    if not target then
        local grave, body, bodySquare, reason, terminal = burialPairFor(order, state, context, actor)
        if not grave then
            if terminal then
                if reason == "no_bodies_near_open_grave" and settings.digIfNeeded == true then
                    return digNext(actor, order, state, context, true)
                end
                return blockOrder(order, reason or "no_open_grave")
            end
            return true, reason or "production_scan_pending"
        end
        local key = bodyKey(body)
        claim(key, order.id, context.actorId)
        claim(grave.key, order.id, context.actorId)
        target = {
            body = body, bodySquare = bodySquare, key = key,
            grave = { x = grave.x, y = grave.y, z = grave.z },
            graveInfo = grave, graveKey = grave.key,
        }
        state.buryTarget = target
    end
    return Disposal.startBurial(actor, order, state, context, target)
end

-- ---------------------------------------------------------------------------
-- Collect and burn the dead
-- ---------------------------------------------------------------------------
-- One worker moves one body at a time: picked in a camp or lumber area, taken
-- hold of with the stock grapple, dragged to the order's burial ground or
-- pyre, laid down and found again by its haul tag (the drop respawns the body
-- as a new object that keeps its modData). A burial ground buries it; a pyre
-- burns it. Nothing is ever set alight except on a pyre the player marked
-- that passes the fire-safety check. Danger drops the body at once.

-- Classes and sprite families that must not stand near a pyre. Ground cover
-- is judged separately (productionPyreRejectGrass): whether fire crosses
-- grass is the sandbox's call, and the watch stops everyone when it does.
Disposal.HAZARD_CLASSES = {
    IsoTree = "tree_near", IsoDoor = "structure_near", IsoWindow = "structure_near",
    IsoThumpable = "structure_near", IsoBarricade = "structure_near",
    IsoCurtain = "structure_near", IsoGenerator = "generator_near",
}
Disposal.STRUCTURE_PREFIXES = {
    "walls_", "fencing_", "fixtures_", "furniture_", "appliances_", "location_",
    "construction_", "industry_", "carpentry_", "crafted_", "lighting_",
    "recreational_", "street_", "security_",
}
Disposal.VEGETATION_PREFIXES = {
    "vegetation_farming", "vegetation_foliage", "vegetation_ornamental",
    "vegetation_trees", "f_bushes", "f_flowerbed",
}
Disposal.GRASS_PREFIXES = {
    "e_newgrass", "blends_grassoverlays", "vegetation_groundcover", "d_plants",
}
Disposal.tagSerial = 0

-- Areas ----------------------------------------------------------------------

function Disposal.zones()
    local base = SC.BaseLife and type(SC.BaseLife.active) == "function"
        and SC.BaseLife.active() or nil
    return base and base.zones or {}
end

function Disposal.inside(zone, x, y, z)
    if type(zone) ~= "table" or x == nil or y == nil then return false end
    x, y = math.floor(x), math.floor(y)
    return x >= zone.x1 and x <= zone.x2 and y >= zone.y1 and y <= zone.y2
        and math.floor(tonumber(z) or 0) == (tonumber(zone.z) or 0)
end

-- Chebyshev distance from a tile to the zone rectangle; 0 inside it.
function Disposal.ringDistance(zone, x, y)
    return math.max(0, zone.x1 - x, x - zone.x2, zone.y1 - y, y - zone.y2)
end

-- Burial grounds and pyres are destinations, never sources.
function Disposal.inDisposalArea(x, y, z)
    for _, zone in ipairs(Disposal.zones()) do
        if (zone.kind == "burial" or zone.kind == "pyre") and Disposal.inside(zone, x, y, z) then
            return true
        end
    end
    return false
end

-- A burial ground or pyre in the reach band needs reach admission for its
-- trips; collection that includes lumber areas always may cross the band.
function Disposal.zoneNeedsReach(zone)
    if type(zone) ~= "table" then return false end
    if zone.kind == "lumber" then return true end
    if type(SC.BaseLife.zoneInsideAreaUnion) ~= "function" then return false end
    return SC.BaseLife.zoneInsideAreaUnion(zone, Disposal.zones()) ~= true
end

function Disposal.reach(order, zone)
    if order.operation == "collect_bodies" and type(order.settings) == "table"
        and order.settings.fromLumber == true then
        return true
    end
    return Disposal.zoneNeedsReach(zone)
end

-- Bodies ---------------------------------------------------------------------

function Disposal.bodyData(body)
    local data = body ~= nil and U().modData(body) or nil
    return type(data) == "table" and data or nil
end

function Disposal.bodyAt(body, square)
    local present = false
    U().squareStaticMovingObjects(square, function(object)
        if object == body then
            present = true
            return false
        end
    end, 16)
    return present
end

function Disposal.hasBody(square)
    local found = false
    U().squareStaticMovingObjects(square, function(object)
        if U().instanceOf(object, "IsoDeadBody") then
            found = true
            return false
        end
    end, 16)
    return found
end

function Disposal.descriptorName(body)
    local descriptor, ok = invoke(body, "getDescriptor")
    if not ok or descriptor == nil then return nil end
    local first, firstOk = invoke(descriptor, "getForename")
    local last, lastOk = invoke(descriptor, "getSurname")
    first = firstOk and type(first) == "string" and first or ""
    last = lastOk and type(last) == "string" and last or ""
    local name = first .. ((first ~= "" and last ~= "") and " " or "") .. last
    if name == "" then return nil end
    local female, femaleOk = invoke(descriptor, "isFemale")
    return name, femaleOk and (female == true and "female" or "male") or "unknown"
end

-- Only an exact, unique match in the companion death register names a body;
-- anything uncertain stays an unnamed stranger. A player body that matches
-- no fallen companion (the player's own) is never touched.
function Disposal.identity(body)
    local name, gender = Disposal.descriptorName(body)
    local community = SC.Community
    if name and type(community) == "table" and type(community.deathMatching) == "function" then
        local ok, subjectId, row = pcall(community.deathMatching, name)
        if ok and subjectId ~= nil and type(row) == "table" then
            local known = row.subjectGender or "unknown"
            if known == "unknown" or gender == "unknown" or known == gender then
                return "fallen", { name = row.subjectName or name,
                    displayName = row.subjectDisplayName or row.subjectName or name,
                    subjectId = subjectId }
            end
        end
    end
    local player, playerOk = invoke(body, "isPlayer")
    if playerOk and player == true then return "protected" end
    return "ordinary"
end

function Disposal.recoversBelongings(order)
    return order.operation == "collect_bodies" and order.settings.autoCorpsekeeper == true
        and not order.settings.inferredCorpsekeeper
end

function Disposal.belongingsFloor(actor, item, firstFit)
    local floor = SC.FloorSort
    if floor and floor.corpseBelongingsDestination then
        return floor.corpseBelongingsDestination(actor, item, firstFit)
    end
end

function Disposal.belongingsClaim(body, order, actor)
    local data = Disposal.bodyData(body)
    local receipt = data and data.LF_PyreBelongings
    if type(receipt) ~= "table" then return true end
    local owner = SC.BaseLife.productionOrder(receipt.orderId)
    if owner and assigned(owner, receipt.workerId)
        and SC.BaseLife.productionOrderLive(receipt.orderId) ~= false then
        return receipt.orderId == order.id and receipt.workerId == actorId(actor)
    end
    data.LF_PyreBelongings = nil
    return true
end

-- Returns the identity and the fallen record, or nil and a reason. Burning
-- never takes a fallen companion; nothing ever takes an unmatched player.
function Disposal.candidate(body, order, actor, burning, recoverBelongings)
    if not U().instanceOf(body, "IsoDeadBody") then return nil end
    local data = Disposal.bodyData(body)
    if data and data[Production.BURNED_TAG] ~= nil then return nil, "burned" end
    if Disposal.haulRefused(data) then return nil, "haul_refused" end
    if not Disposal.belongingsClaim(body, order, actor) then return nil, "corpse_belongings_claimed" end
    local eligible, why = bodyEligible(body, order, actor, recoverBelongings)
    if not eligible then return nil, why end
    local kind, fallen = Disposal.identity(body)
    if kind == "protected" then return nil, "protected_body" end
    if kind == "fallen" and burning then return nil, "fallen_companion" end
    return kind, fallen
end

function Disposal.newTag(order, id)
    Disposal.tagSerial = Disposal.tagSerial + 1
    return tostring(order.id) .. "|" .. tostring(id) .. "|" .. tostring(now()) .. "|"
        .. tostring(Disposal.tagSerial)
end

function Disposal.setTag(body, tag)
    local data = Disposal.bodyData(body)
    if not data then return false end
    data[Production.HAUL_TAG] = tag
    return data[Production.HAUL_TAG] == tag
end

function Disposal.clearTag(body)
    local data = Disposal.bodyData(body)
    if data and data[Production.HAUL_TAG] ~= nil then
        data[Production.HAUL_TAG] = nil
        return true
    end
    return false
end

-- Find a laid-down body by its haul tag, nearest ring first.
function Disposal.findTagged(origin, tag, radius)
    local x, y, z = U().position(origin)
    if x == nil or tag == nil then return nil end
    x, y, z = math.floor(x), math.floor(y), math.floor(z or 0)
    for ring = 0, radius do
        for dy = -ring, ring do
            for dx = -ring, ring do
                if math.max(math.abs(dx), math.abs(dy)) == ring then
                    local square = U().gridSquare(x + dx, y + dy, z)
                    local found
                    U().squareStaticMovingObjects(square, function(object)
                        local data = Disposal.bodyData(object)
                        if data and data[Production.HAUL_TAG] == tag then
                            found = object
                            return false
                        end
                    end, 16)
                    if found then return found, square end
                end
            end
        end
    end
    return nil
end

function Disposal.sources(order, zone)
    local settings = type(order.settings) == "table" and order.settings or {}
    local result = {}
    -- Bodies already inside the burial ground only need the last few steps.
    if zone.kind == "burial" then result[1] = zone end
    for _, source in ipairs(Disposal.zones()) do
        if (source.kind == "area" and settings.fromCamp == true)
            or (source.kind == "lumber" and settings.fromLumber == true) then
            result[#result + 1] = source
        end
    end
    return result
end

-- Round robin over the source areas, each with its own resumable scan. Only
-- a full pass over every area without an eligible body is terminal.
function Disposal.nextSource(actor, order, state, context, zone)
    local sources = Disposal.sources(order, zone)
    if #sources == 0 then return nil, "no_collection_areas", true end
    local search = state.collect
    if type(search) ~= "table" then
        search = { index = 1, done = {}, carrying = 0, seen = {} }
        state.collect = search
    end
    local burning = zone.kind == "pyre"
    local recover = burning and Disposal.recoversBelongings(order)
        and Disposal.belongingsFloor(actor, nil, true) ~= nil
    local budget = (validNumber(U().config("productionCorpseScanSquaresPerSlice"))
        or SC.Config.defaults.productionCorpseScanSquaresPerSlice)
    local pendingReason
    for _ = 1, #sources do
        if search.index > #sources then search.index = 1 end
        local source = sources[search.index]
        if not search.done[source.id] then
            local purpose = "corpse:" .. tostring(source.id)
            local candidate, reason, terminal = nextZoneCandidate(order, purpose, source,
                function(square, x, y, z)
                    if source.kind ~= "burial" and Disposal.inDisposalArea(x, y, z) then return nil end
                    local found
                    U().squareStaticMovingObjects(square, function(object)
                        local kind, detail = Disposal.candidate(object, order, actor, burning, recover)
                        if kind then
                            found = {
                                key = bodyKey(object), body = object, square = square,
                                x = x, y = y, z = z, identity = kind, fallen = detail,
                                purpose = purpose, sourceZone = source,
                            }
                            return false
                        end
                        local key = bodyKey(object)
                        if detail == "carries_items" and not search.seen[key]
                            and search.carrying < 99 then
                            search.seen[key] = true
                            search.carrying = search.carrying + 1
                        end
                    end, 16)
                    return found
                end, context.actorId, false, budget)
            if candidate then return candidate, reason, false end
            if not terminal then
                -- A pass that ended incomplete (unloaded squares) or is
                -- cooling down must not starve the other areas: look at the
                -- next one this update and come back to this one later.
                if reason ~= "production_area_scan_incomplete"
                    and reason ~= "production_candidates_waiting" then
                    return nil, reason, false
                end
                pendingReason = pendingReason or reason
            else
                search.done[source.id] = true
            end
        end
        search.index = search.index + 1
    end
    if pendingReason then return nil, pendingReason, false end
    local carrying = search.carrying
    state.collect = nil
    if carrying > 0 then return nil, "bodies_carry_items:" .. tostring(carrying), true end
    return nil, "no_bodies_in_collection_areas", true
end

-- Graves ---------------------------------------------------------------------

-- An open grave for the next body: remembered graves first, then any grave in
-- the burial ground. A fallen companion needs an empty one of their own.
function Disposal.openGrave(order, context, needEmpty)
    local function usable(info)
        return info ~= nil and info.spriteType == "sprite1" and graveOpen(info)
            and (needEmpty ~= true or info.corpses == 0)
            and not claimActive(info.key, context.actorId)
    end
    for _, point in ipairs(order.graves or {}) do
        local info = primaryGraveAt(point)
        if usable(info) then return info end
    end
    local zone = zoneFor(order)
    if not zone then return nil end
    for y = zone.y1, zone.y2 do
        for x = zone.x1, zone.x2 do
            for _, object in ipairs(graveObjects(U().gridSquare(x, y, zone.z))) do
                local info = graveInfo(object)
                if usable(info) then
                    SC.BaseLife.noteProductionGrave(order.id, { x = info.x, y = info.y, z = info.z })
                    return info
                end
            end
        end
    end
    return nil
end

-- A fallen companion's grave keeps their name on both halves: nobody else is
-- ever buried in it, its ceremony speaks the name and a cross is always
-- queued. The base history remembers where they lie.
function Disposal.markFallenGrave(info, fallen)
    local name = type(fallen) == "table" and fallen.name or nil
    if type(name) ~= "string" or name == "" then return false end
    local displayName = type(fallen.displayName) == "string" and fallen.displayName ~= ""
        and fallen.displayName or name
    local halves = { info.object }
    local px, py = gravePartner(info)
    for _, object in ipairs(graveObjects(U().gridSquare(px, py, info.z))) do
        local data = U().modData(object)
        if type(data) == "table" and data.spriteType == "sprite2" then
            halves[#halves + 1] = object
        end
    end
    for _, object in ipairs(halves) do
        local data = U().modData(object)
        if type(data) == "table" then
            data[Production.FALLEN_NAME] = name
            data[Production.FALLEN_DISPLAY_NAME] = displayName
            invoke(object, "transmitModData")
        end
    end
    info.fallenName = name
    info.fallenDisplayName = displayName
    noteOwnershipMutation()
    metrics.fallenBuried = metrics.fallenBuried + 1
    SC.BaseLife.noteProductionCounter("fallenBuried", 1)
    SC.BaseLife.noteHistory("fallen_buried", {
        name = name, displayName = displayName,
        subjectId = fallen.subjectId, x = info.x, y = info.y, z = info.z,
    })
    return true
end

-- Lower one body into its reserved grave. Shared by graveside burial and body
-- collection; a collected body carries its haul tag and, for a fallen
-- companion, the name its grave will keep.
function Disposal.startBurial(actor, order, state, context, target)
    local grave = target.graveInfo
    if not grave then
        releaseClaim(target.key, context.actorId)
        releaseClaim(target.graveKey, context.actorId)
        state.buryTarget = nil
        return false, "production_grave_unavailable"
    end
    local square = U().gridSquare(grave.x, grave.y, grave.z)
    if not square then
        releaseClaim(target.key, context.actorId)
        releaseClaim(target.graveKey, context.actorId)
        state.buryTarget = nil
        return false, "production_target_unloaded"
    end
    state.phase = "approaching"
    local approach, approachReason = approachSquare(actor, square, "move_to_production_grave",
        nil, Disposal.reach(order, zoneFor(order)))
    if approach == "failed" then
        releaseClaim(target.key, context.actorId)
        releaseClaim(target.graveKey, context.actorId)
        state.buryTarget = nil
        return blockOrder(order, approachReason)
    end
    if approach ~= "arrived" then return true, approachReason end
    if not tagBody(target.body, target.bodySquare, actor) then
        noteCandidateFailure(order, "body", target.key, "body_tag_failed")
        releaseClaim(target.key, context.actorId)
        releaseClaim(target.graveKey, context.actorId)
        state.buryTarget = nil
        return false, "body_tag_failed"
    end
    -- Burial is irreversible: prove again, here, that nothing protected is
    -- still on this body.
    local permitted, permittedReason = disposalStillPermitted(target.body, order, actor)
    if not permitted then
        untagBody(target.body, actor)
        noteCandidateFailure(order, "body", target.key, permittedReason or "belongings_changed")
        releaseClaim(target.key, context.actorId)
        releaseClaim(target.graveKey, context.actorId)
        state.buryTarget = nil
        return false, permittedReason or "belongings_changed"
    end
    local accepted, moveReason = U().move(actor, "walk", {
        action = "bury_body", grave = grave.object, bodySquare = target.bodySquare,
        targetSquare = square,
    })
    if accepted ~= true and transientRejection(moveReason) then
        untagBody(target.body, actor)
        return true, moveReason
    end
    if accepted ~= true or not workActive(actor, "bury_body") then
        untagBody(target.body, actor)
        noteCandidateFailure(order, "body", target.key, moveReason)
        releaseClaim(target.key, context.actorId)
        releaseClaim(target.graveKey, context.actorId)
        state.buryTarget = nil
        return false, moveReason or "production_bury_rejected"
    end
    state.work = {
        kind = "bury_body", body = target.body, bodySquare = target.bodySquare,
        key = target.key, graveKey = target.graveKey,
        grave = { x = grave.x, y = grave.y, z = grave.z }, corpsesBefore = grave.corpses,
        startedAt = now(), fallen = target.fallen, haulTag = target.haulTag,
    }
    state.buryTarget = nil
    state.phase = "burying"
    return true, "production_burying"
end

-- A collected body laid at the graveside keeps its burial target until the
-- burial starts; a vanished body or a full grave returns it to the pool.
function Disposal.resumeBurial(actor, order, state, context)
    local target = state.buryTarget
    local info = primaryGraveAt(target.grave)
    if not Disposal.bodyAt(target.body, target.bodySquare) or not graveOpen(info)
        or (target.fallen ~= nil and info.corpses > 0) then
        releaseClaim(target.key, context.actorId)
        releaseClaim(target.graveKey, context.actorId)
        state.buryTarget = nil
        return nil
    end
    target.graveInfo = info
    claim(target.key, order.id, context.actorId)
    claim(target.graveKey, order.id, context.actorId)
    return Disposal.startBurial(actor, order, state, context, target)
end

-- A grave closes when it is full, at once when it holds a fallen companion,
-- and (all) when the order is done.
function Disposal.closeGraves(actor, order, state, context, all)
    for _, point in ipairs(order.graves or {}) do
        local info = primaryGraveAt(point)
        if info and not info.filled and info.corpses > 0 and (all == true
            or info.fallenName ~= nil or info.corpses >= graveCapacity(info.object)) then
            return fillGrave(actor, order, state, info, context)
        end
    end
    return nil
end

-- Pyre safety ----------------------------------------------------------------

function Disposal.spriteName(object)
    local name, ok = invoke(object, "getSpriteName")
    if ok and type(name) == "string" then return name end
    local sprite, spriteOk = invoke(object, "getSprite")
    if spriteOk and sprite ~= nil then
        local spriteName, nameOk = invoke(sprite, "getName")
        if nameOk and type(spriteName) == "string" then return spriteName end
    end
    return ""
end

function Disposal.prefixed(name, prefixes)
    for _, prefix in ipairs(prefixes) do
        if string.sub(name, 1, #prefix) == prefix then return true end
    end
    return false
end

function Disposal.objectHazard(object)
    for className, reason in pairs(Disposal.HAZARD_CLASSES) do
        if U().instanceOf(object, className) then return reason end
    end
    local container, containerOk = invoke(object, "getContainer")
    if containerOk and container ~= nil then return "container_near" end
    local name = Disposal.spriteName(object)
    if Disposal.prefixed(name, Disposal.STRUCTURE_PREFIXES) then return "structure_near" end
    if Disposal.prefixed(name, Disposal.VEGETATION_PREFIXES) then return "vegetation_near" end
    if U().config("productionPyreRejectGrass") == true
        and Disposal.prefixed(name, Disposal.GRASS_PREFIXES) then
        return "grass"
    end
    return nil
end

function Disposal.squareHazard(square, onPyre)
    if onPyre then
        local outside, outsideOk = invoke(square, "isOutside")
        if (outsideOk and outside == false) or inRoom(square) then return "indoors" end
    end
    local vehicle, vehicleOk = invoke(square, "getVehicleContainer")
    if vehicleOk and vehicle ~= nil then return "vehicle_near" end
    if treeOn(square) then return "tree_near" end
    local items, itemsOk = invoke(square, "getWorldObjects")
    if itemsOk and items ~= nil and U().listSize(items) > 0 then return "loose_items" end
    local floor = invoke(square, "getFloor")
    local hazard
    U().squareObjects(square, function(object)
        if object ~= floor then hazard = Disposal.objectHazard(object) end
        if hazard then return false end
    end, 32)
    return hazard
end

-- The only place anything is set alight. Checked when the zone is drawn,
-- when an order is created and again before every ignition.
function Production.validatePyreZone(zone)
    if type(zone) ~= "table" or tonumber(zone.x1) == nil then return false, "invalid_zone" end
    if (tonumber(zone.z) or 0) ~= 0 then return false, "not_ground_level" end
    local clearance = math.max(0, math.floor((validNumber(U().config("productionPyreClearance"))
        or SC.Config.defaults.productionPyreClearance)))
    local distance = math.max(clearance,
        math.floor((validNumber(U().config("productionPyreStructureDistance"))
            or SC.Config.defaults.productionPyreStructureDistance)))
    for _, storage in ipairs(SC.BaseLife.storageRows(nil, false)) do
        local sx, sy = tonumber(storage.x), tonumber(storage.y)
        if sx and sy and (tonumber(storage.z) or 0) == zone.z
            and Disposal.ringDistance(zone, math.floor(sx), math.floor(sy)) <= distance then
            return false, "storage_near"
        end
    end
    for y = zone.y1 - distance, zone.y2 + distance do
        for x = zone.x1 - distance, zone.x2 + distance do
            local ring = Disposal.ringDistance(zone, x, y)
            local square = U().gridSquare(x, y, zone.z)
            if square == nil then
                if ring <= clearance then return false, "area_unloaded" end
            else
                local building, buildingOk = invoke(square, "getBuilding")
                if (buildingOk and building ~= nil) or inRoom(square) then
                    return false, ring == 0 and "indoors" or "building_near"
                end
                if ring <= clearance then
                    local hazard = Disposal.squareHazard(square, ring == 0)
                    if hazard then return false, hazard end
                end
            end
        end
    end
    return true
end

function Disposal.squareOnFire(square)
    if square == nil then return false end
    local fire, ok = invoke(square, "haveFire")
    return ok and fire == true
end

-- IsoFire saves its own IsoObject mod data. Tag that exact native fire rather
-- than the whole zone or tile, so a later accidental ignition stays eligible.
function Production.isIntentionalPyre(square)
    local fire = square and select(1, invoke(square, "getFire"))
    if not fire or select(1, invoke(fire, "hasModData")) ~= true then return false end
    local data = U().modData(fire)
    return type(data) == "table" and type(data.LF_IntentionalPyreOrder) == "string"
end

function Disposal.pyreBurning(zone)
    for y = zone.y1, zone.y2 do
        for x = zone.x1, zone.x2 do
            if Disposal.squareOnFire(U().gridSquare(x, y, zone.z)) then return true end
        end
    end
    return false
end

-- Fire on any tile beyond the pyre and its margin is a spreading fire.
function Disposal.fireSpread(zone)
    local margin = math.max(0, math.floor((validNumber(U().config("productionBurnFireSpreadMargin"))
        or SC.Config.defaults.productionBurnFireSpreadMargin)))
    local reach = margin + 3
    for y = zone.y1 - reach, zone.y2 + reach do
        for x = zone.x1 - reach, zone.x2 + reach do
            if Disposal.ringDistance(zone, x, y) > margin
                and Disposal.squareOnFire(U().gridSquare(x, y, zone.z)) then
                return true
            end
        end
    end
    return false
end

-- Supplies, weather and bystanders ---------------------------------------------

function Disposal.petrolFluid()
    local fluids = type(_G) == "table" and rawget(_G, "Fluid") or nil
    if fluids == nil then return nil end
    local ok, petrol = pcall(function() return fluids.Petrol end)
    return ok and petrol or nil
end

function Disposal.petrolAmount(item)
    local petrol = Disposal.petrolFluid()
    if item == nil or petrol == nil then return 0 end
    local fluid, fluidOk = invoke(item, "getFluidContainer")
    if not fluidOk or fluid == nil then return 0 end
    local contains, containsOk = invoke(fluid, "contains", petrol)
    if not containsOk or contains ~= true then return 0 end
    local amount, amountOk = invoke(fluid, "getAmount")
    return amountOk and tonumber(amount) or 0
end

-- ISBurnCorpseAction takes ZomboidGlobals.BurnCorpsePetrolAmount per body.
function Disposal.fuelPerBody()
    local globals = type(_G) == "table" and rawget(_G, "ZomboidGlobals") or nil
    local ok, amount = pcall(function() return globals.BurnCorpsePetrolAmount end)
    return ok and tonumber(amount) or 0.1
end

function Disposal.isLighter(item)
    if item == nil or not notBroken(item) then return false end
    local fullType = U().itemType(item)
    if fullType ~= "Base.Lighter" and fullType ~= "Base.Matches"
        and U().itemHasTag(item, "StartFire") ~= true then
        return false
    end
    local uses, usesOk = invoke(item, "getCurrentUsesFloat")
    return not usesOk or tonumber(uses) == nil or tonumber(uses) > 0
end

function Disposal.supplyMatches(item, kind)
    if kind == "lighter" then return Disposal.isLighter(item) end
    return Disposal.petrolAmount(item) >= Disposal.fuelPerBody() - 0.001
end

function Disposal.inventorySupply(actor, kind)
    for _, item in ipairs(U().inventoryItemsDeep(U().inventory(actor), 256)) do
        if Disposal.supplyMatches(item, kind) then return item end
    end
    return nil
end

function Disposal.missingSupply(actor)
    if not Disposal.inventorySupply(actor, "lighter") then return "lighter" end
    if not Disposal.inventorySupply(actor, "petrol") then return "petrol" end
    return nil
end

function Disposal.storageSupply(actor, kind)
    for _, storage in ipairs(SC.BaseLife.storageRows(nil, true)) do
        local container = SC.BaseLife.resolveContainer(storage)
        if container then
            for _, item in ipairs(storageItemSlice(container)) do
                if Disposal.supplyMatches(item, kind) and not protectedItem(item, actor)
                    and sourceItemAvailable(storage, U().itemType(item)) then
                    return storage, container, item
                end
            end
        end
    end
    return nil
end

-- Same verified storage withdrawal as tools; a missing supply blocks with a
-- readable reason and re-checks on the ordinary retry cadence.
function Disposal.fetchSupply(actor, order, state, kind)
    if not SC.BaseWork or type(SC.BaseWork.withdrawFromStorage) ~= "function" then
        return blockOrder(order, "base_work_unavailable")
    end
    local pending = state.supplyFetch
    if pending and (pending.kind ~= kind
        or U().inventoryContains(pending.container, pending.item) ~= true) then
        pending, state.supplyFetch = nil, nil
    end
    if not pending then
        local storage, container, item = Disposal.storageSupply(actor, kind)
        if not storage then
            return blockOrder(order, kind == "lighter" and "missing_lighter" or "missing_fuel")
        end
        pending = { kind = kind, storage = storage, container = container, item = item }
        state.supplyFetch = pending
    end
    state.phase = "fetching_tool"
    local ok, reason = SC.BaseWork.withdrawFromStorage(actor, state, pending.storage,
        pending.container, pending.item)
    if ok == true and reason == "base_supply_taken" then
        state.supplyFetch = nil
        return true, "production_supply_taken"
    end
    if ok ~= true then
        state.supplyFetch = nil
        return false, reason or "production_supply_fetch_failed"
    end
    return true, reason
end

function Disposal.raining()
    if type(getClimateManager) ~= "function" then return false end
    local ok, manager = pcall(getClimateManager)
    if not ok or manager == nil then return false end
    local raining, called = invoke(manager, "isRaining")
    return called and raining == true
end

function Disposal.requireDry(order)
    return type(order.settings) ~= "table" or order.settings.requireDry ~= false
end

-- Nobody but the igniter stands within reach of the body being lit.
function Disposal.bystanderNear(actor, square)
    local limit = (validNumber(U().config("productionPyreBystanderDistance"))
        or SC.Config.defaults.productionPyreBystanderDistance)
    local function near(other)
        return other ~= nil and other ~= actor and not U().isDead(other)
            and U().distance(other, square) <= limit
    end
    if type(getPlayer) == "function" then
        local ok, player = pcall(getPlayer)
        if ok and near(player) then return true end
    end
    for _, other in ipairs(U().registryLiving(32)) do
        if near(other) then return true end
    end
    return false
end

-- Burning --------------------------------------------------------------------

function Disposal.watchSquare(actor, zone)
    local distance = math.max(1, math.floor((validNumber(U().config("productionPyreWatchDistance"))
        or SC.Config.defaults.productionPyreWatchDistance)))
    local cx, cy = math.floor((zone.x1 + zone.x2) / 2), math.floor((zone.y1 + zone.y2) / 2)
    local best, bestDistance
    for _, point in ipairs({
        { zone.x1 - distance, cy }, { zone.x2 + distance, cy },
        { cx, zone.y1 - distance }, { cx, zone.y2 + distance },
    }) do
        local square = U().gridSquare(point[1], point[2], zone.z)
        if square and U().isSquareFree(square) and not Disposal.squareOnFire(square) then
            local value = U().distance(actor, square)
            if bestDistance == nil or value < bestDistance then best, bestDistance = square, value end
        end
    end
    return best
end

-- Stand clear of a burning pyre: at least the watch distance from every tile.
function Disposal.keepWatch(actor, order, zone)
    local distance = math.max(1, math.floor((validNumber(U().config("productionPyreWatchDistance"))
        or SC.Config.defaults.productionPyreWatchDistance)))
    local x, y = U().position(actor)
    if x ~= nil and Disposal.ringDistance(zone, math.floor(x), math.floor(y)) >= distance then
        return "production_watching_fire"
    end
    local square = Disposal.watchSquare(actor, zone)
    if not square or not SC.Navigation or type(SC.Navigation.requestAny) ~= "function" then
        return "production_watching_fire"
    end
    local accepted, reason = SC.Navigation.requestAny(actor, { square }, "walk", {
        action = "move_to_pyre_watch", targetSquare = square, arrivalDistance = 0.8,
        workCampOnly = true, workReach = Disposal.reach(order, zone),
    })
    if accepted == true then return reason or "production_moving_to_watch" end
    return "production_watching_fire"
end

-- The free pyre tile nearest the middle, so a body laid there lands inside.
function Disposal.freePyreSquare(zone)
    local cx, cy = (zone.x1 + zone.x2) / 2, (zone.y1 + zone.y2) / 2
    local best, bestScore
    for y = zone.y1, zone.y2 do
        for x = zone.x1, zone.x2 do
            local square = U().gridSquare(x, y, zone.z)
            if square and U().isSquareFree(square) and not Disposal.squareOnFire(square)
                and not Disposal.hasBody(square) then
                local score = math.abs(x - cx) + math.abs(y - cy)
                if bestScore == nil or score < bestScore then best, bestScore = square, score end
            end
        end
    end
    return best
end

function Disposal.releaseBurnTarget(state, context)
    local target = state.burnTarget
    state.burnTarget = nil
    if target then releaseClaim(target.key, context.actorId) end
end

-- Fire beyond the pyre: every worker stops (the order blocks), nobody lights
-- anything again until the player presses Retry.
function Disposal.fireEmergency(actor, order, state, context)
    local native = natives()
    if state.work and workActive(actor, state.work.kind) then
        cancelWork(actor, "production_fire_spread")
    end
    if native and type(native.isDraggingCorpse) == "function" and native.isDraggingCorpse(actor) then
        SC.Call.checked("production", "fire-emergency-release-corpse", native.releaseCorpse, actor)
    end
    speak(actor, "burn.fire_spread", nil, tostring(order.id) .. ":" .. tostring(now()),
        context.runtime)
    SC.BaseLife.noteHistory("pyre_fire_spread", { orderId = order.id, zoneId = order.zoneId })
    Disposal.abandonHaul(state, context)
    Disposal.releaseBurnTarget(state, context)
    state.work, state.burn = nil, nil
    releaseClaim("pyre:" .. tostring(order.zoneId), context.actorId)
    U().stop(actor)
    return blockOrder(order, "fire_spread")
end

-- Strip a stationary corpse at the pyre. Each batch uses normal inventory
-- capacity and the existing exact production cargo marker. After a reload
-- the marker tells the worker to deliver cargo before resuming the fire.
function Disposal.takeBelongings(actor, order, state, context, target)
    local body = target.body
    if not Disposal.bodyAt(body, target.square)
        or select(1, invoke(body, "getStaticMovingObjectIndex")) == -1 then
        return false, "corpse_belongings_access_lost"
    end
    local eligible, why = Disposal.candidate(body, order, actor, true, true)
    if not eligible then return false, why end
    local bodyInventory = select(1, invoke(body, "getContainer"))
    local items = U().inventoryItems(bodyInventory, 8)
    if #items == 0 then
        local data = Disposal.bodyData(body)
        if data then data.LF_PyreBelongings = nil end
        return nil
    end
    if not U().directInteractionAccess(actor, target.square) then
        return false, "corpse_belongings_access_lost"
    end
    local data, inventory = Disposal.bodyData(body), U().inventory(actor)
    if not data or not inventory or not SC.WorkTransport then
        return false, "corpse_belongings_unavailable"
    end
    local moved, reason = 0, nil
    for _, item in ipairs(items) do
        local destination, why = Disposal.belongingsFloor(actor, item, true)
        if not destination then
            reason = why or "corpse_belongings_floor_missing"
            break
        end
        if not markCargo(item, order.id) then
            reason = "production_marker_failed"
            break
        end
        local transferred, failure = SC.WorkTransport.transferVerified(bodyInventory, inventory, item, actor)
        if not transferred then
            if U().inventoryContains(bodyInventory, item) then clearCargo(item, order.id) end
            reason = failure
            break
        end
        data.LF_PyreBelongings = { orderId = order.id, workerId = context.actorId }
        invoke(item, "setAttachedSlot", -1)
        invoke(item, "setAttachedSlotType", nil)
        invoke(item, "setAttachedToModel", nil)
        moved = moved + 1
    end
    if moved == 0 then return blockOrder(order, reason or "corpse_belongings_unavailable") end
    state.belongingsPending = true
    state.phase = "sorting_belongings"
    return true, "production_corpse_belongings_collected"
end

-- Finish sorting-floor cargo before taking the trash to a different mark.
function Disposal.nextBelonging(inventory, orderId)
    local isTrash = SC.Logistics and SC.Logistics.isTrash
    if not isTrash then return markedCargo(inventory, orderId) end
    local trash
    for _, item in ipairs(U().inventoryItems(inventory, math.huge)) do
        if cargoOrder(item) == orderId then
            if not isTrash(item) then return item end
            trash = trash or item
        end
    end
    return trash
end

-- Keep unreadable links distinct from confirmed absence. A native item can
-- reacquire a different wrapper, or a player can take it before the next poll.
function Disposal.belongingsDropOutcome(inventory, pending)
    local utility, item = U(), pending.item
    local carried = utility.containerContainsIdentity(inventory, item)
    local owner, ownerRead = invoke(item, "getContainer")
    local wrapper, wrapperRead = invoke(item, "getWorldItem")
    if carried == nil or not ownerRead or not wrapperRead then return nil end

    local x, y, z = utility.position(pending.square)
    local destination = x ~= nil and utility.gridSquare(x, y, z) or nil
    local previous
    if destination == pending.square then
        previous = utility.worldItemPresent(destination, pending.wrapper)
    end
    if previous == true and wrapper ~= pending.wrapper then
        local oldItem, read = invoke(pending.wrapper, "getItem")
        if not read or oldItem == item then return nil end
        previous = false
    end
    -- Stock removal can leave the old object's back-pointer on the item
    -- after both square lists have stopped owning the wrapper.
    if wrapper ~= nil and wrapper == pending.wrapper and previous == false then
        local wrapped, itemRead = invoke(wrapper, "getItem")
        local square, squareRead = invoke(wrapper, "getSquare")
        if itemRead and wrapped == item and squareRead
            and (square == nil or square == pending.square) then wrapper = nil end
    end

    if carried then
        if owner == inventory and wrapper == nil then return "carried" end
        return nil
    end
    if owner ~= nil then
        if owner ~= inventory and wrapper == nil
            and utility.containerContainsIdentity(owner, item) == true then return "external" end
        return nil
    end
    if wrapper ~= nil then
        local wrapped, itemRead = invoke(wrapper, "getItem")
        local square, squareRead = invoke(wrapper, "getSquare")
        if not itemRead or wrapped ~= item or not squareRead or not square then return nil end
        local wx, wy, wz = utility.position(square)
        if wx == nil or utility.gridSquare(wx, wy, wz) ~= square then return nil end
        local present
        if wrapper == pending.wrapper and square == pending.square then present = previous
        else present = utility.worldItemPresent(square, wrapper) end
        if present ~= true then return nil end
        return square == destination and "floor" or "external"
    end
    if previous == false then return "missing" end
end

function Disposal.reconcileBelongingsDrop(inventory, order, state)
    local pending = state.belongingsDrop
    local outcome = Disposal.belongingsDropOutcome(inventory, pending)
    if not outcome then return nil end
    if outcome ~= "carried" then clearCargo(pending.item, order.id) end
    state.belongingsDrop, state.belongingsDestination = nil, nil
    return outcome
end

function Disposal.deliverBelongings(actor, order, state, context, zone)
    if not Disposal.recoversBelongings(order) or state.belongingsPending == false then return nil end
    local inventory = U().inventory(actor)
    if state.belongingsDrop and not Disposal.reconcileBelongingsDrop(inventory, order, state) then
        return blockOrder(order, "corpse_belongings_drop_unverified")
    end
    local item = Disposal.nextBelonging(inventory, order.id)
    if not item then
        state.belongingsPending, state.belongingsDestination = false, nil
        return nil
    end
    if threatNearby(actor, context.runtime) then return false, "unsafe_area" end
    state.belongingsPending = true
    local destination = state.belongingsDestination
    if not destination or destination.item ~= item then
        local reason
        destination, reason = Disposal.belongingsFloor(actor, item)
        if not destination then return blockOrder(order, reason or "corpse_belongings_floor_missing") end
        destination.item = item
        state.belongingsDestination = destination
    end
    local target = state.burnTarget
    if target and zone then
        claim("pyre:" .. tostring(zone.id), order.id, context.actorId)
        claim(target.key, order.id, context.actorId)
    end
    state.phase = "sorting_belongings"
    if not SC.FloorSort.canDropCorpseBelongings(actor, destination.zoneId, destination.square, item) then
        local approach, reason = approachSquare(actor, destination.square,
            "move_to_corpse_belongings_floor", nil, SC.BaseLife.isInside(actor) ~= true)
        if approach == "failed" then
            state.belongingsDestination = nil
            return blockOrder(order, reason or "corpse_belongings_floor_unreachable")
        end
        if approach ~= "arrived" then return true, reason end
        if not SC.FloorSort.canDropCorpseBelongings(actor, destination.zoneId, destination.square, item) then
            state.belongingsDestination = nil
            return blockOrder(order, "corpse_belongings_floor_unavailable")
        end
    end
    local dropped, wrapper = U().dropItem(inventory, destination.square, item)
    if not dropped then return blockOrder(order, "corpse_belongings_drop_unverified") end
    state.belongingsDrop = { square = destination.square, wrapper = wrapper, item = item }
    local outcome = Disposal.reconcileBelongingsDrop(inventory, order, state)
    if not outcome then return blockOrder(order, "corpse_belongings_drop_unverified") end
    if outcome == "floor" then return true, "production_corpse_belongings_delivered" end
    if outcome == "carried" then return true, "production_corpse_belongings_retry" end
    return true, "production_corpse_belongings_reconciled"
end

-- One body, one fire. The igniter stands beside the body with the lighter and
-- the petrol can in hand, then watches from a distance.
function Disposal.ignite(actor, order, state, context, zone, target)
    local pyreKey = "pyre:" .. tostring(zone.id)
    if claimActive(pyreKey, context.actorId) then
        state.phase = "watching"
        return true, Disposal.keepWatch(actor, order, zone)
    end
    claim(pyreKey, order.id, context.actorId)
    claim(target.key, order.id, context.actorId)
    local safe, unsafe = Production.validatePyreZone(zone)
    if safe ~= true then
        Disposal.releaseBurnTarget(state, context)
        releaseClaim(pyreKey, context.actorId)
        return blockOrder(order, "pyre_unsafe:" .. tostring(unsafe))
    end
    if Disposal.requireDry(order) and Disposal.raining() then
        Disposal.releaseBurnTarget(state, context)
        releaseClaim(pyreKey, context.actorId)
        speak(actor, "burn.rain", nil, pyreKey, context.runtime)
        return blockOrder(order, "raining")
    end
    local missing = Disposal.missingSupply(actor)
    if missing then return Disposal.fetchSupply(actor, order, state, missing) end
    state.phase = "approaching"
    local approach, approachReason = approachSquare(actor, target.square, "move_to_pyre_body",
        nil, Disposal.reach(order, zone))
    if approach == "failed" then
        noteCandidateFailure(order, "pyre-body", target.key, approachReason, zone)
        Disposal.releaseBurnTarget(state, context)
        releaseClaim(pyreKey, context.actorId)
        return false, approachReason
    end
    if approach ~= "arrived" then return true, approachReason end
    if threatNearby(actor, context.runtime) then return false, "unsafe_area" end
    if Disposal.recoversBelongings(order) then
        local handled, reason, terminal = Disposal.takeBelongings(actor, order, state, context, target)
        if handled == false then
            if terminal ~= true then noteCandidateFailure(order, "pyre-body", target.key, reason, zone) end
            Disposal.releaseBurnTarget(state, context)
            releaseClaim(pyreKey, context.actorId)
        end
        if handled ~= nil then return handled, reason, terminal end
    end
    if Disposal.bystanderNear(actor, target.square) then
        state.phase = "watching"
        return true, "pyre_bystander_near"
    end
    -- Lighting the pyre is irreversible: prove again that this body carries
    -- nothing protected, and never light on an incomplete look.
    local permitted, permittedReason = disposalStillPermitted(target.body, order, actor)
    if not permitted then
        noteCandidateFailure(order, "pyre-body", target.key,
            permittedReason or "belongings_changed", zone)
        Disposal.releaseBurnTarget(state, context)
        releaseClaim(pyreKey, context.actorId)
        return false, permittedReason or "belongings_changed"
    end
    local accepted, reason = U().move(actor, "walk", {
        action = "burn_body", body = target.body,
        lighter = Disposal.inventorySupply(actor, "lighter"),
        petrol = Disposal.inventorySupply(actor, "petrol"), targetSquare = target.square,
        onPyreIgnited = function(square, fire)
            if square ~= target.square or not fire then return end
            local data = U().modData(fire)
            if type(data) == "table" then data.LF_IntentionalPyreOrder = order.id end
        end,
    })
    if accepted ~= true and transientRejection(reason) then return true, reason end
    if accepted ~= true or not workActive(actor, "burn_body") then
        noteCandidateFailure(order, "pyre-body", target.key, reason, zone)
        Disposal.releaseBurnTarget(state, context)
        releaseClaim(pyreKey, context.actorId)
        return false, reason or "production_burn_rejected"
    end
    local x, y, z = U().position(target.square)
    state.work = {
        kind = "burn_body", body = target.body, key = target.key, zoneId = zone.id,
        x = x, y = y, z = z or 0, startedAt = now(),
    }
    state.burnTarget = nil
    state.phase = "burning"
    return true, "production_burning"
end

-- The vanilla action starts a real fire on the corpse tile; only that fire
-- proves the ignition. The lit body is marked so it is never lit twice.
function Disposal.pollBurn(actor, order, state, context)
    local work = state.work
    local pyreKey = "pyre:" .. tostring(work.zoneId)
    claim(pyreKey, order.id, context.actorId)
    claim(work.key, order.id, context.actorId)
    if workActive(actor, "burn_body") then
        if actionTimedOut(state) then
            local cancelled, cancelReason = cancelWork(actor, "production_burn_timeout")
            if cancelled ~= true then return false, cancelReason or "burn_cancel_failed" end
            state.work = nil
            releaseClaim(pyreKey, context.actorId)
            releaseClaim(work.key, context.actorId)
            return blockOrder(order, "burn_timeout")
        end
        return true, "production_burning"
    end
    if work.finishedAt == nil then
        local finished, finishReason = finishWork(actor)
        if finished ~= true then return false, finishReason or "burn_finish_failed" end
        work.finishedAt = now()
    end
    local lit = Disposal.squareOnFire(U().gridSquare(work.x, work.y, work.z))
    if not lit and now() - work.finishedAt < (validNumber(U().config("productionBurnIgniteVerifyMs"))
        or SC.Config.defaults.productionBurnIgniteVerifyMs) then
        return true, "production_burn_verifying"
    end
    state.work = nil
    if not lit then
        releaseClaim(pyreKey, context.actorId)
        releaseClaim(work.key, context.actorId)
        noteCandidateFailure(order, "pyre-body", work.key, "burn_unverified", zoneFor(order))
        if Disposal.raining() then return blockOrder(order, "raining") end
        state.burnFailures = (state.burnFailures or 0) + 1
        if state.burnFailures >= (validNumber(U().config("productionCandidateMaxAttempts"))
            or SC.Config.defaults.productionCandidateMaxAttempts) then
            state.burnFailures = 0
            return blockOrder(order, "burn_unverified")
        end
        return false, "burn_unverified"
    end
    state.burnFailures = 0
    local data = Disposal.bodyData(work.body)
    if data then data[Production.BURNED_TAG] = tostring(order.id) end
    Disposal.clearTag(work.body)
    SC.BaseLife.noteProductionCounter("pyresLit", 1)
    speak(actor, Disposal.contextVoice("burn.ignite"), nil, work.key, context.runtime, "burn.ignite")
    state.burn = {
        key = work.key, body = work.body, x = work.x, y = work.y, z = work.z, litAt = now(),
    }
    state.phase = "watching"
    return true, "production_pyre_lit"
end

-- Watch from a distance until the fire is out (bounded). The body counts once
-- it burned long enough or is gone; a fire the rain put out early is retried
-- later instead.
function Disposal.pollWatch(actor, order, state, context)
    local burn = state.burn
    local zone = zoneFor(order)
    if not zone then
        state.burn = nil
        return blockOrder(order, "invalid_production_zone")
    end
    local pyreKey = "pyre:" .. tostring(zone.id)
    claim(pyreKey, order.id, context.actorId)
    claim(burn.key, order.id, context.actorId)
    state.phase = "watching"
    local current = now()
    if current - (burn.checkedAt or 0) >= 1000 then
        burn.checkedAt = current
        if Disposal.fireSpread(zone) then return Disposal.fireEmergency(actor, order, state, context) end
    end
    local burning = Disposal.pyreBurning(zone)
    local burnedFor = current - burn.litAt
    if burning and burnedFor < (validNumber(U().config("productionBurnWatchMaxMs"))
        or SC.Config.defaults.productionBurnWatchMaxMs) then
        speak(actor, "burn.watch", nil, burn.key .. ":" .. tostring(math.floor(burnedFor / 30000)),
            context.runtime)
        return true, Disposal.keepWatch(actor, order, zone)
    end
    state.burn = nil
    releaseClaim(pyreKey, context.actorId)
    releaseClaim(burn.key, context.actorId)
    if not burning and burnedFor < (validNumber(U().config("productionBurnCreditMs"))
        or SC.Config.defaults.productionBurnCreditMs)
        and Disposal.bodyAt(burn.body, U().gridSquare(burn.x, burn.y, burn.z)) then
        local data = Disposal.bodyData(burn.body)
        if data then data[Production.BURNED_TAG] = nil end
        noteCandidateFailure(order, "pyre-body", burn.key, "burn_went_out", zone)
        if Disposal.raining() then
            speak(actor, "burn.rain", nil, burn.key, context.runtime)
            return blockOrder(order, "raining")
        end
        return false, "burn_went_out"
    end
    local progressed, progressReason = SC.BaseLife.recordProductionProgress(order.id, 1)
    if progressed ~= true then return false, progressReason or "burn_progress_failed" end
    metrics.bodiesBurned = metrics.bodiesBurned + 1
    SC.BaseLife.noteProductionCounter("bodiesBurned", 1)
    if SC.Diary and type(SC.Diary.noteWork) == "function" then
        pcall(SC.Diary.noteWork, actor, "burned", 1)
    end
    if order.operation == "collect_bodies" then
        SC.BaseLife.noteProductionCounter("bodiesCollected", 1)
    end
    if ceremony(actor, { key = "pyre:" .. tostring(burn.key) .. ":" .. tostring(burn.litAt),
        pyre = true }, context.runtime) then
        state.pendingSalute = true
    end
    return true, "production_body_burned"
end

-- Burn the next body lying on the pyre. While the pyre burns, workers keep
-- their distance and watch for spreading fire instead.
function Disposal.burnOnPyre(actor, order, state, context, zone, optional)
    if Disposal.pyreBurning(zone) then
        state.phase = "watching"
        if Disposal.fireSpread(zone) then return Disposal.fireEmergency(actor, order, state, context) end
        return true, Disposal.keepWatch(actor, order, zone)
    end
    local target = state.burnTarget
    if target and not Disposal.bodyAt(target.body, target.square) then
        Disposal.releaseBurnTarget(state, context)
        target = nil
    end
    if not target then
        local carrying = 0
        local recover = Disposal.recoversBelongings(order) and Disposal.belongingsFloor(actor, nil, true) ~= nil
        for y = zone.y1, zone.y2 do
            for x = zone.x1, zone.x2 do
                local square = U().gridSquare(x, y, zone.z)
                U().squareStaticMovingObjects(square, function(object)
                    local key = bodyKey(object)
                    local kind, why = Disposal.candidate(object, order, actor, true, recover)
                    if kind and not claimActive(key, context.actorId)
                        and not onCooldown(order, "pyre-body", key) then
                        target = { body = object, square = square, key = key }
                        return false
                    end
                    if why == "carries_items" then carrying = carrying + 1 end
                end, 16)
                if target then break end
            end
            if target then break end
        end
        if not target then
            if optional then return nil end
            if carrying > 0 then
                return blockOrder(order, "bodies_carry_items:" .. tostring(carrying))
            end
            return blockOrder(order, "no_bodies_on_pyre")
        end
        state.burnTarget = target
    end
    return Disposal.ignite(actor, order, state, context, zone, target)
end

-- Hauling --------------------------------------------------------------------

function Disposal.abandonHaul(state, context)
    local haul = state.haul
    state.haul = nil
    if not haul then return end
    releaseClaim(haul.key, context.actorId)
    if type(haul.destination) == "table" and haul.destination.key then
        releaseClaim(haul.destination.key, context.actorId)
    end
    if haul.pyreKey then releaseClaim(haul.pyreKey, context.actorId) end
end

-- A grab that never becomes a drag cools the body down; repeated failures
-- mean the grapple does not work for this companion at all.
function Disposal.dragFailure(order, state, context, reason)
    local haul = state.haul
    if haul then
        if Disposal.bodyAt(haul.body, haul.square) then Disposal.clearTag(haul.body) end
        noteCandidateFailure(order, haul.purpose, haul.key, reason, haul.sourceZone)
    end
    Disposal.abandonHaul(state, context)
    state.dragFailures = (state.dragFailures or 0) + 1
    if state.dragFailures >= (validNumber(U().config("productionCandidateMaxAttempts"))
        or SC.Config.defaults.productionCandidateMaxAttempts) then
        state.dragFailures = 0
        return blockOrder(order, "drag_unavailable")
    end
    return false, reason
end

-- Let go where the worker stands. The body stays in the world; its stale
-- haul tag is harmless and is overwritten by the next grab.
function Disposal.dropHere(actor, order, state, context, reason, block)
    local native = natives()
    if native and type(native.releaseCorpse) == "function" then
        SC.Call.checked("production", "drop-here-release-corpse", native.releaseCorpse, actor)
    end
    Disposal.abandonHaul(state, context)
    if block == true then return blockOrder(order, reason) end
    return false, reason
end

-- An ordinary route failure while hauling is not a reason to leave a corpse
-- in the kitchen. Retry the grave route briefly, then look for a clear outdoor
-- square on the same floor before giving up the haul. Threats still use the
-- immediate emergency drop above.
function Disposal.clearOutdoorDrop(actor)
    local utility = U()
    local square = utility.squareOf(actor)
    local navigation = SC.Navigation
    local function clear(square)
        return square ~= nil and select(1, invoke(square, "getRoom")) == nil
            and utility.isSquareFree(square) and not Disposal.hasBody(square)
            and not (navigation and type(navigation.doorThresholdSquare) == "function"
                and navigation.doorThresholdSquare(square))
    end
    if not clear(square) then return false end
    -- The hauler crosses the threshold before its trailing grapple does.
    -- Releasing on the first outdoor actor tile leaves the body indoors or
    -- across the doorway. Check the actual body point, not their distance.
    local bx, by = Disposal.bodyPoint(actor)
    if bx == nil then return true end -- Older native providers expose neither point nor facing.
    local _, _, z = utility.position(actor)
    local bodySquare = utility.gridSquare(bx, by, z)
    if not clear(bodySquare) then return false end
    if not utility.sameSquare(square, bodySquare) then
        local sx, sy = utility.position(square)
        if math.abs(math.floor(bx) - math.floor(sx)) > 1
            or math.abs(math.floor(by) - math.floor(sy)) > 1 then return false end
        if navigation and type(navigation.dragEdgeAllowed) == "function" then
            return navigation.dragEdgeAllowed(actor, bodySquare, square, now()) == true
        end
        local reachable, known = invoke(bodySquare, "canReachTo", square)
        if known and reachable ~= true then return false end
    end
    return true
end

function Disposal.safeDropOutside(actor, haul)
    local utility = U()
    local square = utility.squareOf(actor)
    if square == nil then return false, "actor_square_unavailable" end
    if Disposal.clearOutdoorDrop(actor) then return true, "already_outside" end
    if not SC.Navigation or type(SC.Navigation.requestAny) ~= "function" then
        return false, "navigation_unavailable"
    end
    local candidates = haul.safeDropCandidates
    if not candidates or now() - (haul.safeDropScanAt or 0) >= 2000 then
        local x, y, z = utility.position(square)
        candidates = {}
        for radius = 1, 10 do
            for dx = -radius, radius do
                for dy = -radius, radius do
                    if math.max(math.abs(dx), math.abs(dy)) == radius then
                        local target = utility.gridSquare(x + dx, y + dy, z)
                        if target and select(1, invoke(target, "getRoom")) == nil
                            and utility.isSquareFree(target)
                            and not Disposal.hasBody(target)
                            and not utility.sameSquare(target, square)
                            and not (type(SC.Navigation.doorThresholdSquare) == "function"
                                and SC.Navigation.doorThresholdSquare(target)) then
                            candidates[#candidates + 1] = target
                        end
                    end
                end
            end
            if #candidates >= 12 then break end
        end
        haul.safeDropCandidates, haul.safeDropScanAt = candidates, now()
    end
    if #candidates == 0 then return false, "no_outdoor_drop_square" end
    local accepted, reason = SC.Navigation.requestAny(actor, candidates, "walk", {
        action = "drag_body_to_safe_drop", targetSquare = candidates[1],
        arrivalDistance = 0.4, requireSameSquare = true,
        workCampOnly = true, workReach = true, draggingBody = true,
    })
    if accepted ~= true then return false, reason or "safe_drop_path_blocked" end
    if Disposal.clearOutdoorDrop(actor) then
        return true, "outside_reached"
    end
    return nil, reason or "approaching_outdoor_drop"
end

-- Take the body to clear outdoor ground before letting go, for a bounded
-- time only. A room whose only ways out are windows, fences or stairs, or a
-- crowd that never parts, must not keep the hauler towing it forever. Past
-- the limit the body goes down where the hauler stands, the order blocks for
-- its usual retry, and this body is left alone for a while. Upstairs the
-- only outdoor ground is a roof or a balcony, out of every later drag's
-- reach, so the body goes down where the hauler stands.
function Disposal.leaveOutside(actor, order, state, context, haul, reason, refuse)
    if Disposal.upstairs(actor, zoneFor(order) or {}, haul) then
        if refuse == true then Disposal.refuseHaul(haul) end
        return Disposal.dropHere(actor, order, state, context, reason, true)
    end
    haul.outdoorDropSince = haul.outdoorDropSince or now()
    local outside, outsideReason = Disposal.safeDropOutside(actor, haul)
    if outside ~= true then
        if now() - haul.outdoorDropSince < (validNumber(U().config("productionCorpseOutdoorDropMs"))
            or SC.Config.defaults.productionCorpseOutdoorDropMs) then
            if outside == nil then return true, outsideReason end
            return true, "waiting_for_outdoor_drop:" .. tostring(outsideReason)
        end
        Disposal.refuseHaul(haul)
        return Disposal.dropHere(actor, order, state, context, "no_way_out_with_body", true)
    end
    if refuse == true then Disposal.refuseHaul(haul) end
    return Disposal.dropHere(actor, order, state, context, reason, true)
end

function Disposal.emergencyDrop(actor, order, state, context)
    speak(actor, "burial.haul.threat", nil, tostring(now()), context.runtime)
    return Disposal.dropHere(actor, order, state, context, "unsafe_area")
end

-- Reserve where the body goes before touching it: the pyre (one haul at a
-- time) or an open grave, dug first when none is free.
function Disposal.reserveDestination(actor, order, state, context, zone, haul)
    if zone.kind == "pyre" then
        local pyreKey = "pyre:" .. tostring(zone.id)
        if claimActive(pyreKey, context.actorId) then
            state.phase = "watching"
            return true, "production_pyre_claimed"
        end
        claim(pyreKey, order.id, context.actorId)
        haul.pyreKey, haul.destination = pyreKey, { kind = "pyre" }
        return nil
    end
    local grave = Disposal.openGrave(order, context, haul.identity == "fallen")
    if grave then
        claim(grave.key, order.id, context.actorId)
        haul.destination = { kind = "grave", x = grave.x, y = grave.y, z = grave.z, key = grave.key }
        return nil
    end
    -- The new grave is capacity for the collection, never order progress.
    local handled, reason, terminal = digNext(actor, order, state, context, "capacity")
    if reason == "missing_tool:diggrave" and order.settings.autoCorpsekeeper == true then
        local pyre = SC.BaseLife.redirectCorpsekeeperToPyre(order.id)
        if pyre then
            -- Let the normal pyre pass recheck fire, supplies and the body
            -- before claiming it. A burial candidate may have belongings.
            Disposal.abandonHaul(state, context)
            state.collect, state.phase = nil, "seeking"
            Production.retryOrder(order.id)
            print("[LivingFellows][production:" .. tostring(order.id)
                .. "] no digging tool; switched to marked pyre " .. tostring(pyre.id))
            return true, "production_pyre_fallback"
        end
    end
    return handled, reason, terminal
end

-- The side of the body a drag leaves from. A hauler walks backwards facing
-- the body, so grabbing it from the side the route departs by lets the drag
-- start straight away. Grabbed from the other side, the body must swing round
-- the hauler first, and in a furnished room it catches and pins the hauler.
-- Returns the unit direction once the bounded survey settles, else nil.
function Disposal.departure(actor, order, context, zone, haul, reach)
    if haul.departureIgnored == true then return nil end
    local info = haul.departure
    if type(info) == "table" and info.done == true then
        return info.dx ~= nil and info or nil
    end
    local navigation = SC.Navigation
    if not navigation or type(navigation.beginPathSearch) ~= "function"
        or type(navigation.resumePathSearch) ~= "function"
        or type(navigation._workSquareAdmitted) ~= "function" then
        haul.departure = { done = true }
        return nil
    end
    if type(info) ~= "table" then
        local target = Disposal.dropTarget(order, context, zone, haul)
        if not target then
            haul.departure = { done = true }
            return nil
        end
        local intent = { workCampOnly = true, workReach = reach == true }
        local started, job = pcall(navigation.beginPathSearch, haul.square, target, nil, {
            actor = actor, draggingBody = true, alternatives = false,
            nodeBudget = (validNumber(U().config("productionCorpseDepartureNodeBudget"))
                or SC.Config.defaults.productionCorpseDepartureNodeBudget),
            squareAdmission = function(square)
                return navigation._workSquareAdmitted(square, intent)
            end,
        })
        if not started or job == nil then
            haul.departure = { done = true }
            return nil
        end
        info = { job = job, startedAt = now() }
        haul.departure = info
    end
    local resumed, status, path = pcall(navigation.resumePathSearch, info.job,
        (validNumber(U().config("productionCorpseDepartureNodeQuota"))
            or SC.Config.defaults.productionCorpseDepartureNodeQuota))
    if resumed and status == "pending" and now() - info.startedAt < 10000 then return nil end
    info.job, info.done = nil, true
    local first = resumed and type(path) == "table" and path[2] or nil
    local bx, by = U().position(haul.square)
    local fx, fy = U().position(first)
    if bx == nil or fx == nil then return nil end
    local dx, dy = math.floor(fx) - math.floor(bx), math.floor(fy) - math.floor(by)
    local length = math.sqrt(dx * dx + dy * dy)
    if length <= 0 then return nil end
    info.dx, info.dy = dx / length, dy / length
    return info
end

-- Choose a body, reserve where it goes, walk over and take hold of it.
-- Everything a trip needs is checked before a body is touched.
function Disposal.beginHaul(actor, order, state, context, zone)
    local haul = state.haul
    if threatNearby(actor, context.runtime) then
        Disposal.abandonHaul(state, context)
        return false, "unsafe_area"
    end
    if not haul then
        if zone.kind == "pyre" then
            if claimActive("pyre:" .. tostring(zone.id), context.actorId) then
                state.phase = "watching"
                return true, Disposal.keepWatch(actor, order, zone)
            end
            local safe, unsafe = Production.validatePyreZone(zone)
            if safe ~= true then return blockOrder(order, "pyre_unsafe:" .. tostring(unsafe)) end
            if Disposal.requireDry(order) and Disposal.raining() then
                return blockOrder(order, "raining")
            end
            local missing = Disposal.missingSupply(actor)
            if missing then return Disposal.fetchSupply(actor, order, state, missing) end
        end
        state.phase = "seeking"
        local candidate, reason, terminal = Disposal.nextSource(actor, order, state, context, zone)
        if not candidate then
            if terminal then return blockOrder(order, reason) end
            return true, reason
        end
        if lumberNight() and (SC.BaseLife.policies() or {}).workOutsideAtNight ~= true
            and SC.BaseLife.isOutdoorSquare(candidate.square) == true then
            state.collect = nil
            return blockOrder(order, "lumber_night")
        end
        claim(candidate.key, order.id, context.actorId)
        candidate.stage = "destination"
        state.haul, haul = candidate, candidate
    end
    claim(haul.key, order.id, context.actorId)
    if not Disposal.bodyAt(haul.body, haul.square) then
        Disposal.abandonHaul(state, context)
        return false, "body_moved"
    end
    if haul.stage == "destination" then
        local handled, reason, terminal = Disposal.reserveDestination(actor, order, state,
            context, zone, haul)
        if handled ~= nil then return handled, reason, terminal end
        haul.stage = "approach"
    end
    state.phase = "approaching"
    -- Once the hauler steps in towards the body it may leave the tile it
    -- arrived on; the approach must not walk it back while it steps.
    if haul.stepSince == nil then
        local reach = Disposal.reach(order, zone) or SC.BaseLife.isInside(haul.square) ~= true
        local prefer = Disposal.departure(actor, order, context, zone, haul, reach)
        local approach, approachReason = approachSquare(actor, haul.square,
            "move_to_production_body", nil, reach, nil, prefer)
        if approach == "failed" and prefer ~= nil then
            -- The departure side can be out of reach on foot; any side will do.
            haul.departureIgnored = true
            return true, "production_departure_side_unreachable"
        end
        if approach == "failed" then
            noteCandidateFailure(order, haul.purpose, haul.key, approachReason, haul.sourceZone)
            Disposal.abandonHaul(state, context)
            return false, approachReason
        end
        if approach ~= "arrived" then return true, approachReason end
        if type(haul.departure) == "table" and haul.departure.done ~= true then
            return true, "production_departure_survey"
        end
    end
    if not Disposal.stepToBody(actor, haul) then return true, "stepping_to_body" end
    if SC.Downtime and SC.Downtime.outfitGroup then
        haul.outfitGroup = SC.Downtime.outfitGroup(select(1, U().call(haul.body, "getOutfitName")))
    end
    local tag = Disposal.newTag(order, context.actorId)
    if not Disposal.setTag(haul.body, tag) then
        noteCandidateFailure(order, haul.purpose, haul.key, "body_tag_failed", haul.sourceZone)
        Disposal.abandonHaul(state, context)
        return false, "body_tag_failed"
    end
    local accepted, reason = U().move(actor, "walk", {
        action = "grab_body", body = haul.body, targetSquare = haul.square,
    })
    if accepted ~= true and transientRejection(reason) then
        Disposal.clearTag(haul.body)
        return true, reason
    end
    if accepted ~= true or not workActive(actor, "grab_body") then
        Disposal.clearTag(haul.body)
        return Disposal.dragFailure(order, state, context, reason or "production_grab_rejected")
    end
    haul.tag = tag
    state.work = { kind = "grab_body", key = haul.key, startedAt = now() }
    state.phase = "grabbing"
    return true, "production_grabbing"
end

-- Arriving on the tile beside a body is not reaching it: a body lies anywhere
-- in its tile, and live the pick-up began up to two tiles from it, the hands
-- reaching for the floor beside it. The hauler steps in until the body is
-- within reach, checked again as soon as the step is taken, for a few
-- seconds at most; where no step can be taken it takes hold from where it
-- stands, as before.
function Disposal.stepToBody(actor, haul)
    local utility = U()
    local bx, by, bz = utility.position(haul.body)
    local ax, ay = utility.position(actor)
    if bx == nil or ax == nil then return true end
    local reach = (validNumber(U().config("productionCorpseGrabReach")) or SC.Config.defaults.productionCorpseGrabReach)
    local function within()
        local x, y = utility.position(actor)
        return x ~= nil and math.sqrt((bx - x) ^ 2 + (by - y) ^ 2) <= reach
    end
    if within() then
        haul.stepSince = nil
        return true
    end
    haul.stepSince = haul.stepSince or now()
    if now() - haul.stepSince > (validNumber(U().config("productionCorpseGrabStepMs"))
        or SC.Config.defaults.productionCorpseGrabStepMs) then
        haul.stepSince = nil
        return true
    end
    local dx, dy = bx - ax, by - ay
    local distance = math.sqrt(dx * dx + dy * dy)
    local stand = math.max(0.3, reach - 0.2)
    local tx, ty = bx - dx / distance * stand, by - dy / distance * stand
    local moved, reason = utility.move(actor, "walk", {
        action = "move_to_production_body", dx = tx - ax, dy = ty - ay,
        targetPosition = { x = tx, y = ty, z = bz }, movementTarget = true,
        movementArrivalTolerance = 0.06, movementTargetTtlMs = 750,
        targetSquare = haul.square,
    })
    if moved ~= true and not transientRejection(reason)
        and not string.find(tostring(reason), "actor_state_busy", 1, true) then
        haul.stepSince = nil
        return true
    end
    if within() then
        haul.stepSince = nil
        return true
    end
    return false
end

-- The grab is proven only by a real grapple (isDraggingCorpse) shortly after
-- the vanilla action finishes.
function Disposal.pollGrab(actor, order, state, context)
    local work, haul = state.work, state.haul
    if workActive(actor, "grab_body") then
        if actionTimedOut(state) then
            local cancelled, cancelReason = cancelWork(actor, "production_grab_timeout")
            if cancelled ~= true then return false, cancelReason or "grab_cancel_failed" end
            state.work = nil
            return Disposal.dragFailure(order, state, context, "grab_timeout")
        end
        return true, "production_grabbing"
    end
    if work.finishedAt == nil then
        local finished, finishReason = finishWork(actor)
        if finished ~= true then return false, finishReason or "grab_finish_failed" end
        work.finishedAt = now()
    end
    local native = natives()
    local dragging = native ~= nil and type(native.isDraggingCorpse) == "function"
        and native.isDraggingCorpse(actor) == true
    if not dragging then
        if haul and now() - work.finishedAt < (validNumber(U().config("productionCorpseDragStartMs"))
            or SC.Config.defaults.productionCorpseDragStartMs) then
            return true, "production_grab_verifying"
        end
        state.work = nil
        return Disposal.dragFailure(order, state, context, "grab_unverified")
    end
    state.work = nil
    if not haul then return Disposal.dropHere(actor, order, state, context, "production_haul_missing") end
    state.dragFailures = 0
    haul.stage, haul.dragStartedAt = "dragging", now()
    haul.dragProgressAt, haul.dragVisited, haul.dragVisitedCount = now(), nil, 0
    haul.windowSearched, haul.routeBlockedSince, haul.outdoorDropSince = nil, nil, nil
    haul.windowScan = nil
    metrics.bodiesDragged = metrics.bodiesDragged + 1
    state.phase = "dragging"
    speak(actor, Disposal.contextVoice("burial.haul.start", haul), nil, haul.tag, context.runtime, "burial.haul.start")
    return true, "production_dragging"
end

-- Where a dragged body is laid down: beside its reserved grave (switching to
-- another open grave if that one filled up), or on the free pyre tile
-- nearest the middle of the pyre.
function Disposal.dropTarget(order, context, zone, haul)
    if zone.kind == "pyre" then
        local square = haul.dropSquare
        if square and (Disposal.hasBody(square) or Disposal.squareOnFire(square)) then square = nil end
        if not square then
            square = Disposal.freePyreSquare(zone)
            haul.dropSquare = square
        end
        return square, nil
    end
    local info = primaryGraveAt(haul.destination)
    if not graveOpen(info) or (haul.identity == "fallen" and info.corpses > 0) then
        if type(haul.destination) == "table" then
            releaseClaim(haul.destination.key, context.actorId)
        end
        info = Disposal.openGrave(order, context, haul.identity == "fallen")
        if not info then return nil end
        claim(info.key, order.id, context.actorId)
        haul.destination = { kind = "grave", x = info.x, y = info.y, z = info.z, key = info.key }
    end
    local px, py = gravePartner(info)
    return U().gridSquare(info.x, info.y, info.z), {
        { x = info.x, y = info.y, z = info.z }, { x = px, y = py, z = info.z },
    }
end

-- Where the dragged body is: the grappled body itself, which trails the
-- hauler with a lag while it moves. Without it, the point a third of a tile
-- ahead of the hauler's feet, where a settled body rests (it walks backwards
-- facing it). Nil when neither can be read.
function Disposal.bodyPoint(actor)
    local gx, gy = U().position(select(1, invoke(actor, "getGrapplingTarget")))
    if gx ~= nil then return gx, gy end
    local x, y = U().position(actor)
    local forward = select(1, invoke(actor, "getForwardDirection"))
    local fx = tonumber((select(1, invoke(forward, "getX"))))
    local fy = tonumber((select(1, invoke(forward, "getY"))))
    if x == nil or fx == nil or fy == nil then return nil end
    local lead = (validNumber(U().config("productionCorpseDragLead")) or SC.Config.defaults.productionCorpseDragLead)
    return x + fx * lead, y + fy * lead
end

-- Whether the body is over a tile, at least a sixth of a tile in from its
-- edges: live, a body put down right at an edge came to rest past it.
function Disposal.bodyOver(actor, square)
    local bx, by = Disposal.bodyPoint(actor)
    local sx, sy = U().position(square)
    if bx == nil or sx == nil then return false end
    local margin = (validNumber(U().config("productionCorpseTileMargin")) or SC.Config.defaults.productionCorpseTileMargin)
    local fx, fy = bx - math.floor(sx), by - math.floor(sy)
    return fx >= margin and fx <= 1 - margin and fy >= margin and fy <= 1 - margin
end

-- The nearest of the eight neighbours of a tile along a direction
-- (2.414 = tan 67.5 degrees).
local function neighbourAlong(square, dx, dy)
    local x, y, z = U().position(square)
    if x == nil or (dx == 0 and dy == 0) then return nil end
    local ax, ay = math.abs(dx), math.abs(dy)
    local sx, sy = dx > 0 and 1 or -1, dy > 0 and 1 or -1
    if ax > 2.414 * ay then dx, dy = sx, 0
    elseif ay > 2.414 * ax then dx, dy = 0, sy
    else dx, dy = sx, sy end
    return U().gridSquare(math.floor(x) + dx, math.floor(y) + dy, z)
end

-- Where the hauler heads to lay a body on a pyre tile. Walking backwards, it
-- drags the body about a third of a tile behind it, so a hauler that stopped
-- on the pyre tile left the body short of it; on a one-tile pyre the body
-- landed off the pyre whenever it came at it from the same side. The
-- hauler first drags onto the pyre tile; if the body is not over it yet, it
-- carries on to the tile past it in the way it is walking (it faces the body
-- behind it), and the body is laid down once it is over the pyre tile
-- (Disposal.bodyOver). Where its facing cannot be read, the tile past the
-- pyre lies along the line from where it took hold. Without a free tile
-- there it stops on the pyre tile. Returns the tile and whether reaching it
-- ends the drag.
function Disposal.pyreStand(actor, haul, target, reach)
    local utility = U()
    local targetKey = utility.squareKey(target)
    if haul.pyreStand and haul.pyreStandFor == targetKey then return haul.pyreStand, true end
    local stand
    local bx, by = Disposal.bodyPoint(actor)
    if bx ~= nil then
        if not utility.sameSquare(actor, target) then return target, false end
        local ax, ay = utility.position(actor)
        stand = neighbourAlong(target, ax - bx, ay - by)
    else
        local tx, ty = utility.position(target)
        local gx, gy = utility.position(haul.square)
        if tx == nil or gx == nil then return target end
        stand = neighbourAlong(target, math.floor(tx) - math.floor(gx),
            math.floor(ty) - math.floor(gy))
    end
    if stand and select(1, invoke(stand, "getRoom")) == nil and utility.isSquareFree(stand)
        and not Disposal.squareOnFire(stand)
        and SC.BaseLife.admitsWork(stand, { workReach = reach == true }) == true then
        haul.pyreStand, haul.pyreStandFor = stand, targetKey
        return stand, true
    end
    return target, true
end

-- Drag a body to where it is laid on a pyre (Disposal.pyreStand).
function Disposal.dragInto(actor, square, reach)
    if U().sameSquare(actor, square) then return "arrived", "production_in_range" end
    if not SC.Navigation or type(SC.Navigation.requestAny) ~= "function" then
        return "failed", "navigation_unavailable"
    end
    local accepted, reason = SC.Navigation.requestAny(actor, { square }, "walk", {
        action = "drag_body_to_pyre", targetSquare = square, arrivalDistance = 0.5,
        workCampOnly = true, workReach = reach == true, draggingBody = true,
    })
    if accepted ~= true then
        if transientRejection(reason) then return "pending", reason end
        return "failed", reason or "drag_route_blocked"
    end
    if U().sameSquare(actor, square) then return "arrived", "production_in_range" end
    return "pending", reason or "production_dragging"
end

function Disposal.continueDrag(actor, order, state, context, zone)
    local haul = state.haul
    local native = natives()
    if not (native and type(native.isDraggingCorpse) == "function"
        and native.isDraggingCorpse(actor)) then
        -- The grapple ended on its own; the body lies wherever it fell.
        Disposal.abandonHaul(state, context)
        return false, "drag_lost"
    end
    if threatNearby(actor, context.runtime) then
        return Disposal.emergencyDrop(actor, order, state, context)
    end
    if type(haul.destination) == "table" and haul.destination.key then
        claim(haul.destination.key, order.id, context.actorId)
    end
    if haul.pyreKey then claim(haul.pyreKey, order.id, context.actorId) end
    Disposal.noteDragProgress(actor, haul)
    if haul.window then return Disposal.continueToWindow(actor, order, state, context, zone, haul) end
    local elapsed = now() - (haul.dragStartedAt or now())
    if haul.giveUpReason == nil and Disposal.upstairs(actor, zone, haul) then
        -- A drag never takes the stairs, so upstairs the way down is a
        -- window over open ground, looked for straight away.
        local handled, windowReason = Disposal.tryWindow(actor, order, state, context,
            zone, haul, "upstairs")
        if handled ~= nil then return handled, windowReason end
        haul.giveUpReason, haul.giveUpRefuse = "no_safe_window_upstairs", true
    end
    if haul.giveUpReason == nil then
        -- Progress is a tile this drag has not stood on before, so pacing
        -- back and forth on a snagged body does not count. A steady haul
        -- through several doors runs until the outer timeout.
        local stalled = now() - (haul.dragProgressAt or haul.dragStartedAt or now())
            > (validNumber(U().config("productionCorpseDragStallMs")) or SC.Config.defaults.productionCorpseDragStallMs)
        if stalled or elapsed > (validNumber(U().config("productionCorpseDragTimeoutMs"))
            or SC.Config.defaults.productionCorpseDragTimeoutMs) then
            local reason = stalled and "drag_stalled" or "drag_timeout"
            local handled, windowReason = Disposal.tryWindow(actor, order, state, context,
                zone, haul, reason)
            if handled ~= nil then return handled, windowReason end
            haul.giveUpReason, haul.giveUpRefuse = reason, stalled
        end
    end
    if haul.giveUpReason ~= nil then
        return Disposal.leaveOutside(actor, order, state, context, haul,
            haul.giveUpReason, haul.giveUpRefuse == true)
    end
    state.phase = "dragging"
    speak(actor, "burial.haul.drag", nil,
        tostring(haul.tag) .. ":" .. tostring(math.floor(elapsed / 15000)), context.runtime)
    local target, avoid = Disposal.dropTarget(order, context, zone, haul)
    if not target then
        return Disposal.dropHere(actor, order, state, context, "drag_destination_missing")
    end
    local reach = Disposal.reach(order, zone) or SC.BaseLife.isInside(actor) ~= true
    local result, moveReason
    if zone.kind == "pyre" then
        -- The body is laid down the moment it is over the pyre tile, however
        -- far the hauler has stepped into the tile beyond.
        if Disposal.bodyOver(actor, target) then
            result, moveReason = "arrived", "production_body_over_pyre"
        else
            local stand, final = Disposal.pyreStand(actor, haul, target, reach)
            result, moveReason = Disposal.dragInto(actor, stand, reach)
            -- Onto the pyre tile with the body still short of it: carry on.
            if result == "arrived" and not final then
                result, moveReason = "pending", "dragging_across_pyre"
            end
        end
    else
        result, moveReason = approachSquare(actor, target, "drag_body_to_grave", avoid, reach, true)
    end
    if result == "failed" then
        haul.routeBlockedSince = haul.routeBlockedSince or now()
        haul.routeBlockReason = moveReason
        if now() - haul.routeBlockedSince < 15000 then
            return true, "drag_route_replanning:" .. tostring(moveReason)
        end
        local handled, windowReason = Disposal.tryWindow(actor, order, state, context, zone,
            haul, "drag_route_blocked:" .. tostring(moveReason))
        if handled ~= nil then return handled, windowReason end
        return Disposal.leaveOutside(actor, order, state, context, haul,
            "drag_route_blocked:" .. tostring(moveReason), true)
    end
    -- Planning the route is not a stall; the search has its own hard limit.
    if string.sub(tostring(moveReason), 1, 11) == "path_search" then
        haul.dragProgressAt = now()
    end
    haul.routeBlockedSince, haul.routeBlockReason = nil, nil
    haul.outdoorDropSince, haul.windowScan = nil, nil
    if result ~= "arrived" then return true, moveReason end
    local accepted, reason = U().move(actor, "walk", {
        action = "drop_body", targetSquare = U().squareOf(actor),
    })
    -- A short re-drag onto a pyre arrives while the pick-up animation still
    -- locks movement. Wait it out; the drag's stall limit bounds the wait.
    if accepted ~= true and (transientRejection(reason)
        or string.find(tostring(reason), "actor_state_busy", 1, true)) then
        return true, reason
    end
    if accepted ~= true or not workActive(actor, "drop_body") then
        return Disposal.dropHere(actor, order, state, context, reason or "production_drop_rejected")
    end
    state.work = { kind = "drop_body", startedAt = now() }
    state.phase = "placing"
    return true, "production_placing"
end

function Disposal.noteDragProgress(actor, haul)
    local key = U().squareKey(U().squareOf(actor))
    if key == nil then return end
    haul.dragVisited = haul.dragVisited or {}
    if haul.dragVisited[key] then return end
    if (haul.dragVisitedCount or 0) < 512 then
        haul.dragVisited[key] = true
        haul.dragVisitedCount = (haul.dragVisitedCount or 0) + 1
    end
    haul.dragProgressAt = now()
    -- Moving again ends a stall and any window search it began. The search
    -- the outer timeout began runs to the end.
    if type(haul.windowScan) == "table" and haul.windowScan.reason ~= "drag_timeout" then
        haul.windowScan = nil
    end
end

-- The floor a haul ends on: its reserved grave's, else the order's area's.
function Disposal.destinationFloor(zone, haul)
    local destination = type(haul.destination) == "table" and haul.destination or {}
    return math.floor(tonumber(destination.z) or tonumber(zone.z) or 0)
end

-- Whether the hauler stands above the floor its haul ends on.
function Disposal.upstairs(actor, zone, haul)
    local _, _, z = U().position(actor)
    return z ~= nil and math.floor(z) > Disposal.destinationFloor(zone, haul)
end

local function solidFloor(square)
    return square ~= nil and select(1, invoke(square, "TreatAsSolidFloor")) == true
end

-- Where a body put out of an upper window comes down. With no floor outside
-- the window it falls straight down to the first floor below; that must be
-- open, free ground on the grave or pyre floor. A porch roof or a balcony
-- anywhere on the way holds it out of reach, so such a window is refused.
function Disposal.fallLanding(x, y, z, floor, reach)
    local utility = U()
    if solidFloor(utility.gridSquare(x, y, z)) then return nil end
    for level = z - 1, floor + 1, -1 do
        if solidFloor(utility.gridSquare(x, y, level)) then return nil end
    end
    -- A tile without a floor is never free.
    local landing = utility.gridSquare(x, y, floor)
    if landing == nil or select(1, invoke(landing, "getRoom")) ~= nil
        or not utility.isSquareFree(landing) or Disposal.squareOnFire(landing)
        or SC.BaseLife.admitsWork(landing, { workReach = reach }) ~= true then
        return nil
    end
    return landing
end

-- An upper window often looks out over open air, where the game keeps no
-- tile at all. Such a window is read off the indoor tile that holds it, by
-- the edge it stands on. Build 42's edge getters take edge enums rather
-- than a north flag, so the tile's objects are read directly. A frame
-- reports itself climbable even with its glass shut, so the glass window on
-- the same edge decides; a bare frame counts only on its own.
function Disposal.windowOnEdge(owner, north)
    local utility, window, frame = U(), nil, nil
    utility.squareObjects(owner, function(object)
        if select(1, invoke(object, "getNorth")) ~= north then return end
        if utility.instanceOf(object, "IsoWindow") or (utility.instanceOf(object, "IsoThumpable")
            and select(1, invoke(object, "isWindow")) == true) then
            window = object
            return false
        end
        if frame == nil and utility.instanceOf(object, "IsoWindowFrame") then frame = object end
    end, 64)
    if window ~= nil then return window, "window" end
    if frame ~= nil then return frame, "window_frame" end
    return nil
end

-- Starts the search for a window to put the body out of, or returns nil
-- when none can apply. Only an indoor hauler on or above the floor the haul
-- ends on uses one.
function Disposal.beginWindowScan(actor, zone, haul, reach)
    local utility = U()
    local origin = utility.squareOf(actor)
    local here = origin and select(1, invoke(origin, "getRoom")) or nil
    if here == nil or not SC.Navigation
        or type(SC.Navigation.edgeAffordance) ~= "function" then return nil end
    local x, y, z = utility.position(origin)
    x, y, z = math.floor(x), math.floor(y), math.floor(z or 0)
    local floor = Disposal.destinationFloor(zone, haul)
    if z < floor then return nil end
    local radius = math.max(1, math.min(10,
        math.floor((validNumber(U().config("productionCorpseWindowRadius"))
            or SC.Config.defaults.productionCorpseWindowRadius))))
    return { x = x, y = y, z = z, floor = floor, radius = radius, here = here,
        reach = reach == true, cursor = 0 }
end

-- The window between two neighbouring tiles of the scan, or nil. Upstairs
-- the outer tile may be open air the game keeps no tile for; the window is
-- then on the indoor tile's own north or west edge.
local function scanEdge(scan, a, b, step)
    if a and b then
        local edge = SC.Navigation.edgeAffordance(a, b)
        if edge and (edge.kind == "window" or edge.kind == "window_frame")
            and edge.object ~= nil then
            return edge.object, edge.key, a, b
        end
        return nil
    end
    if b == nil or scan.z <= scan.floor then return nil end
    local object, kind = Disposal.windowOnEdge(b, step[2] == 1)
    if object == nil then return nil end
    return object, kind .. ":" .. tostring(object), nil, b
end

-- Looks at the next slice of tiles around the hauler for the nearest open or
-- broken window that leads out of the house onto ground the haul may use:
-- the camp area, or the reach band too when the order may work there. On
-- the floor the haul ends on that is the tile outside the window; upstairs
-- it is where the body falls (Disposal.fallLanding). Windows in the
-- hauler's own room are preferred. Returns true and the best window (or nil)
-- once every tile in the radius has been seen.
function Disposal.resumeWindowScan(actor, scan)
    local utility = U()
    local side = scan.radius * 2 + 1
    local total = side * side
    local stop = math.min(total, scan.cursor
        + math.max(1, math.floor((validNumber(U().config("productionCorpseWindowScanSquares"))
            or SC.Config.defaults.productionCorpseWindowScanSquares))))
    while scan.cursor < stop do
        local x = scan.x + scan.cursor % side - scan.radius
        local y = scan.y + math.floor(scan.cursor / side) - scan.radius
        scan.cursor = scan.cursor + 1
        local a = utility.gridSquare(x, y, scan.z)
        for _, step in ipairs({ { 1, 0 }, { 0, 1 } }) do
            local nx, ny = x + step[1], y + step[2]
            local object, key, a2, b = scanEdge(scan, a,
                utility.gridSquare(nx, ny, scan.z), step)
            local roomA = a2 and select(1, invoke(a2, "getRoom")) or nil
            local roomB = b and select(1, invoke(b, "getRoom")) or nil
            local inside, insideRoom, ox, oy
            if roomA ~= nil and roomB == nil then
                inside, insideRoom, ox, oy = a2, roomA, nx, ny
            elseif roomB ~= nil and roomA == nil then
                inside, insideRoom, ox, oy = b, roomB, x, y
            end
            local landing
            if inside and select(1, invoke(object, "canClimbThrough", actor)) == true
                and utility.isSquareFree(inside) then
                if scan.z > scan.floor then
                    landing = Disposal.fallLanding(ox, oy, scan.z, scan.floor, scan.reach)
                else
                    local outside = utility.gridSquare(ox, oy, scan.z)
                    if utility.isSquareFree(outside)
                        and SC.BaseLife.admitsWork(outside, { workReach = scan.reach }) == true then
                        landing = outside
                    end
                end
            end
            if landing then
                local distance = utility.distance(actor, inside) or math.huge
                local score = distance + (insideRoom == scan.here and 0 or 4)
                if scan.bestScore == nil or score < scan.bestScore then
                    local ix, iy, iz = utility.position(inside)
                    local lx, ly, lz = utility.position(landing)
                    scan.best, scan.bestScore = {
                        object = object, key = key,
                        inside = { x = ix, y = iy, z = iz },
                        outside = { x = lx, y = ly, z = lz },
                        falls = scan.z > scan.floor,
                    }, score
                end
            end
        end
    end
    return scan.cursor >= total, scan.best
end

-- A stalled or blocked drag, or any drag upstairs, may put the body out of
-- one window, once per drag, and pick it up again outside. The search runs
-- a slice per update while the drag waits. Returns nil when no window
-- applies.
function Disposal.tryWindow(actor, order, state, context, zone, haul, reason)
    if haul.windowSearched == true
        or (haul.windowThrows or 0) >= (validNumber(U().config("productionCorpseWindowThrows"))
            or SC.Config.defaults.productionCorpseWindowThrows) then
        return nil
    end
    local scan = haul.windowScan
    if type(scan) ~= "table" then
        local reach = Disposal.reach(order, zone) or SC.BaseLife.isInside(actor) ~= true
        scan = Disposal.beginWindowScan(actor, zone, haul, reach)
        if not scan then
            haul.windowSearched = true
            return nil
        end
        scan.reason, haul.windowScan = reason, scan
    end
    local done, window = Disposal.resumeWindowScan(actor, scan)
    if not done then return true, "searching_for_window" end
    haul.windowScan, haul.windowSearched = nil, true
    if not window then return nil end
    window.since, window.reason, window.reach = now(), scan.reason, scan.reach
    haul.window = window
    haul.routeBlockedSince, haul.routeBlockReason, haul.outdoorDropSince = nil, nil, nil
    haul.dragProgressAt = now()
    return Disposal.continueToWindow(actor, order, state, context, zone, haul)
end

function Disposal.continueToWindow(actor, order, state, context, zone, haul)
    local window = haul.window
    local function abandonWindow(reason)
        haul.window = nil
        haul.giveUpReason, haul.giveUpRefuse = reason, true
        return Disposal.leaveOutside(actor, order, state, context, haul, reason, true)
    end
    if now() - window.since > (validNumber(U().config("productionCorpseWindowDragMs"))
        or SC.Config.defaults.productionCorpseWindowDragMs) then
        return abandonWindow("window_unreachable")
    end
    state.phase = "dragging"
    local inside = U().gridSquare(window.inside.x, window.inside.y, window.inside.z)
    if not inside then return abandonWindow("window_unloaded") end
    if not U().sameSquare(actor, inside) then
        if not SC.Navigation or type(SC.Navigation.requestAny) ~= "function" then
            return abandonWindow("navigation_unavailable")
        end
        local accepted, reason = SC.Navigation.requestAny(actor, { inside }, "walk", {
            action = "drag_body_to_window", targetSquare = inside, arrivalDistance = 0.4,
            requireSameSquare = true, workCampOnly = true, workReach = window.reach == true,
            draggingBody = true,
        })
        if accepted ~= true then
            if transientRejection(reason) then return true, reason end
            return abandonWindow("window_route_blocked:" .. tostring(reason))
        end
        if not U().sameSquare(actor, inside) then return true, reason or "dragging_to_window" end
    end
    if select(1, invoke(window.object, "canClimbThrough", actor)) ~= true then
        return abandonWindow("window_closed")
    end
    local accepted, reason = U().move(actor, "walk", {
        action = "throw_body_window", window = window.object, targetSquare = inside,
    })
    -- The drag and pick-up animations briefly lock movement; wait them out
    -- within this leg's own time limit.
    if accepted ~= true and (transientRejection(reason)
        or string.find(tostring(reason), "actor_state_busy", 1, true)) then
        return true, reason
    end
    if accepted ~= true or not workActive(actor, "throw_body_window") then
        return abandonWindow(reason or "window_throw_rejected")
    end
    haul.windowThrows = (haul.windowThrows or 0) + 1
    state.work = { kind = "throw_body_window", startedAt = now() }
    state.phase = "throwing"
    return true, "production_throwing_body"
end

-- The throw is proven by the grapple ending and the tagged body lying by the
-- window, or where it fell from an upper one. The hauler then walks out, or
-- down the stairs, and takes hold of it again.
function Disposal.pollThrow(actor, order, state, context)
    local work, haul = state.work, state.haul
    local window = haul and haul.window or nil
    if workActive(actor, "throw_body_window") then
        if actionTimedOut(state) then
            local cancelled, cancelReason = cancelWork(actor, "production_throw_timeout")
            if cancelled ~= true then return false, cancelReason or "throw_cancel_failed" end
            state.work = nil
            return Disposal.dropHere(actor, order, state, context, "window_throw_timeout", true)
        end
        return true, "production_throwing_body"
    end
    if work.finishedAt == nil then
        local finished, finishReason = finishWork(actor)
        if finished ~= true then return false, finishReason or "throw_finish_failed" end
        work.finishedAt = now()
    end
    local native = natives()
    local limit = window and window.falls == true
        and (validNumber(U().config("productionCorpseFallVerifyMs")) or SC.Config.defaults.productionCorpseFallVerifyMs)
        or (validNumber(U().config("productionCorpseThrowVerifyMs")) or SC.Config.defaults.productionCorpseThrowVerifyMs)
    if native and type(native.isDraggingCorpse) == "function"
        and native.isDraggingCorpse(actor) == true then
        if now() - work.finishedAt < limit then return true, "production_throw_verifying" end
        state.work = nil
        if not haul then return Disposal.dropHere(actor, order, state, context, "production_haul_missing") end
        haul.window = nil
        haul.giveUpReason, haul.giveUpRefuse = "window_throw_failed", true
        return Disposal.leaveOutside(actor, order, state, context, haul, "window_throw_failed", true)
    end
    if not haul then
        state.work = nil
        return false, "production_haul_missing"
    end
    -- The throw animation lets go of the body anywhere from three to more
    -- than seven seconds after the action ends; the body's flight is timed
    -- from that release.
    work.releasedAt = work.releasedAt or now()
    local verifying = now() - work.releasedAt < limit
    local outside = window and U().gridSquare(window.outside.x, window.outside.y,
        window.outside.z) or nil
    local body, square
    if outside then body, square = Disposal.findTagged(outside, haul.tag, 2) end
    if not body then body, square = Disposal.findTagged(actor, haul.tag, 3) end
    if not body then
        if verifying then return true, "production_throw_verifying" end
        if not work.settleTried then
            work.settleTried = true
            if Disposal.settleStuckBody(actor, haul.tag) then
                work.releasedAt = now()
                return true, "production_throw_verifying"
            end
        end
        state.work = nil
        Disposal.abandonHaul(state, context)
        return false, "thrown_body_lost"
    end
    state.work = nil
    if native and type(native.settleDrag) == "function" then
        SC.Call.checked("production", "settle-after-window-throw", native.settleDrag, actor)
    end
    releaseClaim(haul.key, context.actorId)
    haul.body, haul.square, haul.key = body, square, bodyKey(body)
    claim(haul.key, order.id, context.actorId)
    haul.window, haul.stage, haul.giveUpReason, haul.giveUpRefuse = nil, "approach", nil, nil
    haul.departure, haul.departureIgnored = nil, nil
    state.phase = "approaching"
    -- Still indoors, the body never went out: the throw may be tried once
    -- more from where it lies.
    if select(1, invoke(square, "getRoom")) ~= nil then
        haul.throwMisses = (haul.throwMisses or 0) + 1
        if haul.throwMisses <= (validNumber(U().config("productionCorpseThrowRetries"))
            or SC.Config.defaults.productionCorpseThrowRetries) then
            haul.windowThrows = math.max(0, (haul.windowThrows or 1) - 1)
        end
        return true, "production_throw_missed"
    end
    return true, "production_body_thrown_out"
end

-- A throw the game never carries out leaves the body standing by the window
-- as the zombie it is while dragged, and in single player nothing turns it
-- back into a body. The game's own die() does, where it stands.
function Disposal.settleStuckBody(actor, tag)
    local utility = U()
    local ax, ay, az = utility.position(actor)
    if ax == nil or tag == nil then return false end
    local settled, found = false, false
    for dy = -2, 2 do
        for dx = -2, 2 do
            utility.squareMovingObjects(utility.gridSquare(ax + dx, ay + dy, az),
                function(zombie)
                    if select(1, invoke(zombie, "isReanimatedForGrappleOnly")) == true
                        and select(1, invoke(zombie, "isBeingGrappled")) ~= true then
                        local data = Disposal.bodyData(zombie)
                        if data and data[Production.HAUL_TAG] == tag then
                            found = true
                            settled = select(2, invoke(zombie, "die")) == true
                            return false
                        end
                    end
                end, 16)
            if found then return settled end
        end
    end
    return false
end

-- The drop is proven only by the tagged body lying near the worker again.
function Disposal.pollDrop(actor, order, state, context, options)
    options = type(options) == "table" and options or {}
    local work, haul = state.work, state.haul
    local native = natives()
    if workActive(actor, "drop_body") then
        if actionTimedOut(state) then
            local cancelled, cancelReason = cancelWork(actor, "production_drop_timeout")
            if cancelled ~= true then return false, cancelReason or "drop_cancel_failed" end
            state.work = nil
            return Disposal.dropHere(actor, order, state, context, "drop_timeout")
        end
        return true, "production_placing"
    end
    if work.finishedAt == nil then
        local finished, finishReason = finishWork(actor)
        if finished ~= true then return false, finishReason or "drop_finish_failed" end
        work.finishedAt = now()
    end
    local stillDragging = native ~= nil and type(native.isDraggingCorpse) == "function"
        and native.isDraggingCorpse(actor) == true
    local body, square
    if not stillDragging and haul then body, square = Disposal.findTagged(actor, haul.tag, 2) end
    if not body then
        if now() - work.finishedAt < (validNumber(U().config("productionCorpseDropVerifyMs"))
            or SC.Config.defaults.productionCorpseDropVerifyMs) then
            return true, "production_drop_verifying"
        end
        state.work = nil
        return Disposal.dropHere(actor, order, state, context, "drop_unverified")
    end
    state.work = nil
    if native and type(native.settleDrag) == "function" then
        SC.Call.checked("production", "settle-after-drop", native.settleDrag, actor)
    end
    haul.body, haul.square, haul.key = body, square, bodyKey(body)
    haul.stage = "placed"
    -- A missed drop can land on the other side of the room or beyond a
    -- doorway. The next grab needs a route survey from that new body tile.
    haul.departure, haul.departureIgnored = nil, nil
    claim(haul.key, order.id, context.actorId)
    local voiceTopic, voiceArguments = "burial.haul.drop", nil
    if options.settleOnly ~= true then voiceTopic, voiceArguments = Disposal.dropVoice(body) end
    speak(actor, voiceTopic, voiceArguments, haul.tag, context.runtime, "burial.haul.drop")
    if options.settleOnly == true then
        -- Cancellation may prove the already-finished drop and retain its
        -- landed identity, but it must never cross into burial, ignition, or a
        -- replacement grab. The ordinary update path performs that continuation.
        return true, "production_drop_settled"
    end
    return Disposal.disposePlaced(actor, order, state, context, zoneFor(order))
end

-- A body laid at its destination is buried in its reserved grave or burned on
-- the pyre. One that landed beside the pyre is taken hold of again, bounded.
local function bodyLandedByGrave(bodySquare, grave)
    local x, y, z = U().position(bodySquare)
    if x == nil or y == nil or math.floor(z or 0) ~= grave.z
        or math.abs(math.floor(x) - grave.x) > 2
        or math.abs(math.floor(y) - grave.y) > 2 then return false end
    local graveSquare = U().gridSquare(grave.x, grave.y, grave.z)
    local bodyInRoom = select(1, invoke(bodySquare, "isInARoom")) == true
    local graveInRoom = select(1, invoke(graveSquare, "isInARoom")) == true
    return bodyInRoom == graveInRoom
end

function Disposal.disposePlaced(actor, order, state, context, zone)
    local haul = state.haul
    if not zone then
        Disposal.abandonHaul(state, context)
        return blockOrder(order, "invalid_production_zone")
    end
    if not Disposal.bodyAt(haul.body, haul.square) then
        Disposal.abandonHaul(state, context)
        return false, "body_moved"
    end
    if zone.kind == "pyre" then
        local x, y, z = U().position(haul.square)
        if not Disposal.inside(zone, x, y, z) then
            haul.attempts = (haul.attempts or 0) + 1
            if haul.attempts >= (validNumber(U().config("productionCorpsePlacementAttempts"))
                or SC.Config.defaults.productionCorpsePlacementAttempts) then
                Disposal.clearTag(haul.body)
                Disposal.abandonHaul(state, context)
                return blockOrder(order, "pyre_placement_failed")
            end
            haul.stage, haul.dropSquare, haul.pyreStand = "approach", nil, nil
            return true, "production_replacing_body"
        end
        Disposal.clearTag(haul.body)
        state.haul = nil
        state.burnTarget = { body = haul.body, square = haul.square, key = haul.key }
        return Disposal.burnOnPyre(actor, order, state, context, zone, false)
    end
    local grave = primaryGraveAt(haul.destination)
    if not graveOpen(grave) or (haul.identity == "fallen" and grave.corpses > 0) then
        -- The grave filled up meanwhile; the body waits here for another trip.
        Disposal.clearTag(haul.body)
        Disposal.abandonHaul(state, context)
        return false, "production_grave_unavailable"
    end
    if not bodyLandedByGrave(haul.square, grave) then
        haul.attempts = (haul.attempts or 0) + 1
        if haul.attempts >= (validNumber(U().config("productionCorpsePlacementAttempts"))
            or SC.Config.defaults.productionCorpsePlacementAttempts) then
            Disposal.clearTag(haul.body)
            Disposal.abandonHaul(state, context)
            return blockOrder(order, "grave_placement_failed")
        end
        haul.stage = "approach"
        return true, "production_replacing_body"
    end
    local target = {
        body = haul.body, bodySquare = haul.square, key = haul.key,
        grave = { x = grave.x, y = grave.y, z = grave.z }, graveInfo = grave, graveKey = grave.key,
        fallen = haul.identity == "fallen" and haul.fallen or nil, haulTag = haul.tag,
    }
    state.haul = nil
    state.buryTarget = target
    return Disposal.startBurial(actor, order, state, context, target)
end

-- Orders ---------------------------------------------------------------------

-- A grapple that outlived its haul (cancellation, an emergency drop, a lost
-- record) is let go, and the hand items put away at the grab come back.
function Disposal.settleIdle(actor)
    local state = actorStates[actor]
    if state and state.haul then return end
    local native = natives()
    if not native or type(native.dragSessionActive) ~= "function" then return end
    if type(native.isDraggingCorpse) == "function" and native.isDraggingCorpse(actor) then
        SC.Call.checked("production", "idle-release-corpse", native.releaseCorpse, actor)
    end
    if native.dragSessionActive(actor) then
        SC.Call.checked("production", "idle-settle-drag", native.settleDrag, actor)
    end
end

-- Only a running haul may move a companion with a corpse in tow. A hauler
-- whose order cannot run this pulse (paused, blocked by a co-worker, gone,
-- reassigned), or whose decision turned to other work, lets go first. The
-- body stays in the world and its tag is overwritten by the next grab. A
-- native grab or drop still under way finishes first; its poller reconciles
-- the body and the next call lets go. Once the grapple has ended, a later
-- call puts the hand items from the grab back.
function Production.releaseDrag(actor, reason)
    local state = actor and actorStates[actor] or nil
    local haul = state and state.haul or nil
    local native = natives()
    if not native or type(native.isDraggingCorpse) ~= "function" then
        return false, "natives_unavailable"
    end
    local session = type(native.dragSessionActive) == "function"
        and native.dragSessionActive(actor) == true
    if not haul and not session then return false, "not_hauling" end
    local work = state and state.work or nil
    local haulWork = work and (work.kind == "grab_body" or work.kind == "drop_body"
        or work.kind == "throw_body_window")
    if haulWork and workActive(actor, work.kind) then return false, "haul_action_active" end
    local dragging = native.isDraggingCorpse(actor) == true
    local towing = dragging or (haul ~= nil and haul.stage == "dragging")
    if towing then
        if dragging then
            SC.Call.checked("production", "release-owned-corpse", native.releaseCorpse, actor)
        end
        if haulWork then state.work = nil end
        if haul then Disposal.abandonHaul(state, { actorId = actorId(actor) }) end
        if state then state.phase = "seeking" end
    end
    if session and native.isDraggingCorpse(actor) ~= true
        and type(native.settleDrag) == "function" then
        SC.Call.checked("production", "settle-released-drag", native.settleDrag, actor)
    end
    if not towing then return false, "not_towing" end
    return true, reason or "drag_released"
end

-- A body that could not be taken out is left alone for a while, so the next
-- pass does not grab it straight back into the same dead end. The haul tag
-- survives the grapple's respawn of the body, so it names the body wherever
-- the grapple put it down. Runtime only and bounded.
Disposal.refusedTags, Disposal.refusedOrder = {}, {}

function Disposal.refuseHaul(haul)
    local tag = type(haul) == "table" and haul.tag or nil
    if tag == nil then return false end
    if Disposal.refusedTags[tag] == nil then
        Disposal.refusedOrder[#Disposal.refusedOrder + 1] = tag
    end
    Disposal.refusedTags[tag] = now() + (validNumber(U().config("productionCorpseHaulRefusedMs"))
        or SC.Config.defaults.productionCorpseHaulRefusedMs)
    while #Disposal.refusedOrder > 32 do
        Disposal.refusedTags[table.remove(Disposal.refusedOrder, 1)] = nil
    end
    return true
end

function Disposal.haulRefused(data)
    local tag = type(data) == "table" and data[Production.HAUL_TAG] or nil
    local untilAt = tag ~= nil and Disposal.refusedTags[tag] or nil
    return untilAt ~= nil and now() < untilAt
end

function Disposal.finishCollect(actor, order, state, context, zone)
    if zone.kind == "burial" then
        -- An automatic collection order may contain only one body. Keep an
        -- ordinary grave open for its remaining capacity; named graves and
        -- full graves are closed by the normal closeGraves pass.
        local handled, reason, terminal = Disposal.closeGraves(actor, order, state, context, false)
        if handled ~= nil then return handled, reason, terminal end
    end
    return completeOrder(order, "bodies_collected")
end

function Disposal.updateCollect(actor, order, state, context)
    local work = state.work
    if work then
        if work.kind == "grab_body" then return Disposal.pollGrab(actor, order, state, context) end
        if work.kind == "drop_body" then return Disposal.pollDrop(actor, order, state, context) end
        if work.kind == "throw_body_window" then
            return Disposal.pollThrow(actor, order, state, context)
        end
        if work.kind == "burn_body" then return Disposal.pollBurn(actor, order, state, context) end
        if work.kind == "bury_body" then return pollBury(actor, order, state, context) end
        if work.kind == "fill_grave" then return pollFill(actor, order, state, context) end
        if work.kind == "dig_grave" then return pollDig(actor, order, state, context) end
    end
    if state.burn then return Disposal.pollWatch(actor, order, state, context) end
    local zone = zoneFor(order)
    local delivered, deliveryReason, terminal = Disposal.deliverBelongings(actor, order, state, context, zone)
    if delivered ~= nil then return delivered, deliveryReason, terminal end
    if not zone then return blockOrder(order, "invalid_production_zone") end
    local haul = state.haul
    if haul and haul.stage == "dragging" then
        return Disposal.continueDrag(actor, order, state, context, zone)
    end
    if haul and haul.stage == "placed" then
        return Disposal.disposePlaced(actor, order, state, context, zone)
    end
    if not haul then
        if state.buryTarget then
            local handled, reason, terminal = Disposal.resumeBurial(actor, order, state, context)
            if handled ~= nil then return handled, reason, terminal end
        end
        if zone.kind == "burial" then
            local handled, reason, terminal = Disposal.closeGraves(actor, order, state, context, false)
            if handled ~= nil then return handled, reason, terminal end
        end
        if order.completed >= order.requested then
            return Disposal.finishCollect(actor, order, state, context, zone)
        end
        if zone.kind == "pyre" then
            local handled, reason, terminal = Disposal.burnOnPyre(actor, order, state, context,
                zone, true)
            if handled ~= nil then return handled, reason, terminal end
        end
    end
    return Disposal.beginHaul(actor, order, state, context, zone)
end

function Disposal.updateBurn(actor, order, state, context)
    local work = state.work
    if work and work.kind == "burn_body" then return Disposal.pollBurn(actor, order, state, context) end
    if state.burn then return Disposal.pollWatch(actor, order, state, context) end
    if order.completed >= order.requested then return completeOrder(order, "bodies_burned") end
    local zone = zoneFor(order)
    if not zone or zone.kind ~= "pyre" then return blockOrder(order, "no_pyre_site") end
    return Disposal.burnOnPyre(actor, order, state, context, zone, false)
end

-- ---------------------------------------------------------------------------
-- Registry and public API
-- ---------------------------------------------------------------------------

local FAMILIES = { harvest = true, craft = true, earthwork = true, disposal = true }

function Production.register(descriptor)
    if type(descriptor) ~= "table" or type(descriptor.id) ~= "string"
        or not FAMILIES[descriptor.family] or type(descriptor.update) ~= "function" then
        return false, "invalid_production_descriptor"
    end
    if descriptors[descriptor.id] then return false, "duplicate_production_descriptor" end
    if not SC.BaseLife or type(SC.BaseLife.PRODUCTION_OPERATIONS) ~= "table" then
        return false, "base_life_unavailable"
    end
    if SC.BaseLife.PRODUCTION_OPERATIONS[descriptor.id] == nil then
        if type(descriptor.schema) ~= "table" then return false, "production_schema_missing" end
        local registered, reason = SC.BaseLife.registerProductionOperation(
            descriptor.id, descriptor.schema)
        if registered ~= true then return false, reason end
    end
    descriptors[descriptor.id] = descriptor
    descriptorOrder[#descriptorOrder + 1] = descriptor.id
    return true
end

function Production.descriptor(id)
    return descriptors[id]
end

function Production.operations()
    local result = {}
    for _, id in ipairs(descriptorOrder) do
        local descriptor = descriptors[id]
        local schema = SC.BaseLife.PRODUCTION_OPERATIONS[id] or {}
        result[#result + 1] = {
            id = id, family = descriptor.family, unit = schema.unit,
            zoneKinds = schema.zoneKinds, source = schema.source == true,
            destination = schema.destination, maxRequested = schema.maxRequested,
            defaultRequested = schema.defaultRequested,
        }
    end
    return result
end

local function stateFor(actor, orderId)
    local state = actorStates[actor]
    if not state or state.orderId ~= orderId then
        state = { orderId = orderId, phase = "seeking" }
        actorStates[actor] = state
    end
    return state
end

local function notePhase(orderId, id, phase)
    phases[orderId] = phases[orderId] or {}
    phases[orderId][id] = phase
end

function Production.workerPhase(orderId, workerId)
    return phases[orderId] and phases[orderId][workerId] or nil
end

-- Passive arbitration facts. Only Base duty consumes this opportunity; a
-- newer Follow/Stay/player order does not take an unsolicited return trip.
function Production.settlementFor(actor)
    local id, base = actorId(actor), SC.BaseLife.active()
    for _, job in ipairs(base and base.jobs or {}) do
        local target = job.type == "production" and type(job.target) == "table" and job.target
        local order = target and SC.BaseLife.productionOrder(target.orderId)
        if target and job.assignedId == id and order
            and (job.reservedBy == nil or job.reservedBy == id)
            and (target.toolReturnOnly and target.productionTools
                or order.state == "running" and order.completed >= order.requested) then
            return job
        end
    end
    return nil
end

function Production.toolReserved(item)
    local data = item and U().modData(item)
    if type(data) ~= "table" or data.LF_ProductionToolKey == nil then return false end
    if not SC.BaseLife or type(SC.BaseLife.active) ~= "function" then return true end
    local base = SC.BaseLife.active()
    if not base then return true end
    local nativeId = (invoke(item, "getID"))
    for _, job in ipairs(base and base.jobs or {}) do
        local target = job.type == "production" and type(job.target) == "table" and job.target
        local receipt = target and type(target.productionTools) == "table"
            and target.productionTools[data.LF_ProductionToolKey]
        if target and target.orderId == data[Production.CARGO_MARKER] and type(receipt) == "table"
            and (receipt.stableId and U().itemStableId(item, false) == receipt.stableId
                or not receipt.stableId and nativeId ~= nil
                    and tonumber(receipt.itemId) == tonumber(nativeId)) then return true end
    end
    local orderId = data[Production.CARGO_MARKER]
    if not SC.BaseLife.productionOrder(orderId) and SC.BaseLife.productionOrderLive(orderId) == nil then
        return true
    end
    data[Production.CARGO_MARKER], data.LF_ProductionToolKey = nil, nil
    return false
end

function Production.forgetGoneWorker(orderId, id)
    releaseQuota(orderId, id)
    if phases[orderId] then phases[orderId][id] = nil end
    for key, entry in pairs(claims) do
        if entry.orderId == orderId and entry.actorId == id then claims[key] = nil end
    end
    for actor, state in pairs(actorStates) do
        if state.orderId == orderId and state.job and state.job.assignedId == id then actorStates[actor] = nil end
    end
end

function Production.reconcileExpiredJob(job, ownerId)
    if SC.BaseLife.releaseGoneWorkerJob(job) then return true, "expired_job_worker_gone" end
    local actor = U().resolveActor(ownerId)
    if not actor then return false, "production_recovery_worker_unloaded" end
    local state = actorStates[actor]
    if state and type(job.target) == "table" and state.orderId == job.target.orderId then
        -- A live controller must poll its own rest, route, native result and
        -- timeout. Lease expiry is not permission to erase that state.
        return false, "production_recovery_controller_owned"
    end
    local native = natives()
    if native and native.isWorkActive and native.isWorkActive(actor) then
        return false, "production_recovery_native_active"
    end
    return Production.cancelActor(actor, "production_expired_recovery")
end

function Production.update(actor, baseState, job, runtime)
    processPendingAmen()
    Disposal.settleIdle(actor)
    local orderId = type(job) == "table" and type(job.target) == "table"
        and job.target.orderId or nil
    local order = SC.BaseLife.productionOrder(orderId)
    local state = order and stateFor(actor, order.id)
    if state then
        state.job = job
        local restored, restoreReason = Disposal.restoreToolLoans(actor, order, state, job)
        if restored ~= true then return restored == nil, restoreReason, restored == false end
        if job.target.toolReturnOnly then
            for key in pairs(state.borrowedTools or {}) do
                state.toolReturn = state.toolReturn or { key = key }
                break
            end
            local handled, reason, terminal = returnBorrowedTool(actor, order, state)
            if handled ~= nil then return handled, reason, terminal end
            job.target.toolReturnOnly = nil
            if order.state == "cancelled" or order.state == "completed" then
                SC.BaseLife.completeJob(job.id, actorId(actor), "production_tools_returned")
                return true, "production_tools_returned"
            end
        end
    end
    -- An order that cannot run this pulse never leaves its hauler towing a
    -- body into whatever the decision picks next.
    local function idle(handled, reason, terminal)
        Production.releaseDrag(actor, reason)
        return handled, reason, terminal
    end
    if not order then return idle(false, "production_order_missing", true) end
    if order.state == "paused" then return idle(false, "production_order_paused", false) end
    if order.state == "cancelled" or order.state == "completed" then
        return idle(false, "production_order_" .. order.state, true)
    end
    -- A blocked order re-checks its blocker on a bounded cadence (missing
    -- tool, empty area, no bodies yet) instead of retrying the failed action.
    -- A fire that spread beyond its pyre waits for the player's Retry.
    if order.state == "blocked" and order.blocker ~= "fire_spread"
        and (tonumber(order.retryAt) or 0) <= now()
        and (job.state ~= "blocked" or (tonumber(job.retryAt) or 0) <= now()) then
        SC.BaseLife.reopenProductionOrder(order.id)
    end
    if order.state ~= "running" then
        return idle(false, order.blocker or "production_blocked", false)
    end
    local id = actorId(actor)
    if not assigned(order, id) then return idle(false, "production_worker_not_assigned", true) end
    local descriptor = descriptors[order.operation]
    if not descriptor then return idle(blockOrder(order, "production_operation_unavailable")) end
    state = stateFor(actor, order.id)
    local returnHandled, returnReason, returnTerminal = returnBorrowedTool(actor, order, state)
    if returnHandled ~= nil then return returnHandled, returnReason, returnTerminal end
    -- A finished native action starts the facade's human pacing pause. Never
    -- dispatch into it; active work is still polled so its result is claimed.
    if state.work == nil and actorPacing(actor) then return true, "production_pacing" end
    if state.pendingSalute == true then
        state.pendingSalute = nil
        if SC.Relationship and type(SC.Relationship.playEmote) == "function"
            and not threatNearby(actor, runtime) then
            pcall(SC.Relationship.playEmote, actor, "salute")
            return true, "production_ceremony"
        end
    end
    local context = { runtime = runtime, job = job, actorId = id, baseState = baseState }
    local ok, handled, reason, terminal = pcall(descriptor.update, actor, order, state, context)
    if not ok then
        metrics.errors = metrics.errors + 1
        metrics.lastError = tostring(handled)
        Production.cancelActor(actor, "production_error")
        return blockOrder(order, "production_error")
    end
    -- A blocked/cancelled attempt must not strand a borrowed shovel in the
    -- worker's bag. Reopen only long enough to make the verified return trip,
    -- then restore the original blocker for the management UI.
    -- Kahlua does not reliably publish next(); probe with pairs.
    local borrowedKey
    if terminal == true and order.state == "blocked"
        and type(state.borrowedTools) == "table" then
        for key in pairs(state.borrowedTools) do borrowedKey = key break end
    end
    if borrowedKey ~= nil then
        local key = borrowedKey
        SC.BaseLife.reopenProductionOrder(order.id)
        scheduleToolReturn(state, key)
        state.toolReturn.blocker = reason or order.blocker or "production_blocked"
        notePhase(order.id, id, "returning_tool")
        return true, "production_tool_return_pending", false
    end
    notePhase(order.id, id, state.phase)
    return handled == true, reason, terminal == true
end

-- A finished or cancelled order leaves no work claim behind: clear its cargo
-- markers from the assigned workers so the items become ordinary stock.
function Production.forgetOrder(orderId, workers)
    Production.retryOrder(orderId)
    phases[orderId] = nil
    quotaReservations[orderId] = nil
    for key, entry in pairs(claims) do
        if entry.orderId == orderId then claims[key] = nil end
    end
    for _, workerId in ipairs(type(workers) == "table" and workers or {}) do
        local actor = U().resolveActor(workerId)
        local inventory = actor and U().inventory(actor) or nil
        if inventory then
            for _, item in ipairs(U().inventoryItems(inventory, math.huge)) do
                if not Production.toolReserved(item) then clearCargo(item, orderId) end
            end
        end
        clearSawReceipt(actor, orderId)
    end
    return true
end

function Production.retryOrder(orderId)
    for key in pairs(scans) do
        if string.sub(key, 1, #tostring(orderId) + 1) == tostring(orderId) .. ":" then
            scans[key] = nil
        end
    end
    for _, state in pairs(actorStates) do
        if state.orderId == orderId then
            state.toolLoanScan, state.toolSourceScan = nil, nil
        end
    end
    return true
end

function Production.cancelActor(actor, reason)
    if SC.LogYard and SC.LogYard.cancelActorUnstack then
        local stopped, why = SC.LogYard.cancelActorUnstack(actor, "production")
        if stopped ~= true then return false, why end
    end
    local state = actor and actorStates[actor] or nil
    local receipt = actor and U().modData(actor) or nil
    receipt = type(receipt) == "table" and receipt[Production.SAW_RECEIPT] or nil
    if not state and type(receipt) ~= "table" then return true end
    local native = natives()
    local work = state and state.work or nil
    local orderId = state and state.orderId or (type(receipt) == "table" and receipt.orderId or nil)
    local order = SC.BaseLife and type(SC.BaseLife.productionOrder) == "function"
        and SC.BaseLife.productionOrder(orderId) or nil
    -- Completed native work may already have changed inventory or the world.
    -- Reuse each ordinary poller before teardown so its proof, counters and
    -- follow-up work are committed exactly once. A poller still inside a
    -- bounded verification window keeps ownership and refuses cancellation.
    if work and work.kind ~= "saw_logs" and order
        and not workActive(actor, work.kind) then
        local context = { actorId = actorId(actor), runtime = nil }
        local reconciled, reconcileReason
        if work.kind == "chop_tree" then
            reconciled, reconcileReason = pollChop(actor, order, state, context)
        elseif work.kind == "dig_grave" then
            reconciled, reconcileReason = pollDig(actor, order, state, context)
        elseif work.kind == "fill_grave" then
            reconciled, reconcileReason = pollFill(actor, order, state, context)
        elseif work.kind == "bury_body" then
            reconciled, reconcileReason = pollBury(actor, order, state, context)
        elseif work.kind == "burn_body" then
            reconciled, reconcileReason = Disposal.pollBurn(actor, order, state, context)
        elseif work.kind == "grab_body" then
            reconciled, reconcileReason = Disposal.pollGrab(actor, order, state, context)
        elseif work.kind == "drop_body" then
            reconciled, reconcileReason = Disposal.pollDrop(actor, order, state, context, {
                settleOnly = true,
            })
        elseif work.kind == "throw_body_window" then
            reconciled, reconcileReason = Disposal.pollThrow(actor, order, state, context)
        end
        if state.work ~= nil then
            return false, reconcileReason or "production_reconciliation_pending"
        end
        work = nil
    end
    if work and native and type(native.workKind) == "function"
        and PRODUCTION_WORK_KINDS[native.workKind(actor)] then
        local active = workActive(actor, work.kind)
        local settled, settleReason
        if active then settled, settleReason = cancelWork(actor, reason or "production_cancelled")
        else settled, settleReason = finishWork(actor) end
        if settled ~= true then return false, settleReason or "production_work_cancel_failed" end
    end
    if order and ((work and work.kind == "saw_logs") or type(receipt) == "table") then
        local sawWork = work
        if not sawWork and type(receipt) == "table" then
            sawWork = {
                beforeCount = receipt.beforeCount, beforeIds = receipt.beforeIds,
                log = markedCargo(U().inventory(actor), order.id, "Base.Log"),
                startedAt = receipt.startedAt,
            }
        end
        local reconciled, reconcileReason, committed = reconcileSaw(actor, order, sawWork)
        if reconciled ~= true and committed == true then
            return false, reconcileReason or "saw_reconciliation_failed"
        end
        if committed ~= true then clearSawReceipt(actor, order.id) end
    elseif type(receipt) == "table" then
        clearSawReceipt(actor, orderId)
    end
    if work and work.kind == "bury_body" then untagBody(work.body, actor) end
    -- Never leave a companion holding a body: let go, then hand back the
    -- items the grab put away once the grapple has ended.
    if native and type(native.isDraggingCorpse) == "function" and native.isDraggingCorpse(actor) then
        SC.Call.checked("production", "cancel-release-corpse", native.releaseCorpse, actor)
    end
    if native and type(native.settleDrag) == "function" then
        SC.Call.checked("production", "cancel-settle-drag", native.settleDrag, actor)
    end
    if state and state.visualAt ~= nil and native and type(native.cancelVisual) == "function" then
        SC.Call.checked("production", "cancel-visual",
            native.cancelVisual, actor, reason or "production_cancelled")
    end
    if state and state.job and state.job.target.productionTools then
        -- Cancellation releases movement immediately. The saved job retains
        -- its exact loans until the worker next resumes Base duty; no item is
        -- teleported home and no Follow command is held hostage by a return.
        state.job.target.toolReturnOnly = true
    end
    if state and state.haul and state.haul.body
        and Disposal.bodyAt(state.haul.body, state.haul.square) then
        Disposal.clearTag(state.haul.body)
    end
    local id = actorId(actor)
    releaseQuota(orderId, id)
    for key, entry in pairs(claims) do
        if entry.actorId == id then claims[key] = nil end
    end
    actorStates[actor] = nil
    return true
end

function Production.diagnostics()
    local result = {}
    for key, value in pairs(metrics) do result[key] = value end
    result.chopNativeEvents = chopSession.native == true
    result.chopFallback = chopSession.fallback == true
    result.activeScans, result.claims = 0, 0
    for _ in pairs(scans) do result.activeScans = result.activeScans + 1 end
    for _ in pairs(claims) do result.claims = result.claims + 1 end
    result.pendingAmen = pendingAmen ~= nil
    return result
end

function Production.reset(actor)
    if actor then return Production.cancelActor(actor, "production_reset") end
    local actors = {}
    for value in pairs(actorStates) do actors[#actors + 1] = value end
    for _, value in ipairs(actors) do
        local cancelled, reason = Production.cancelActor(value, "production_reset")
        if cancelled ~= true then return false, reason or "production_reset_failed" end
    end
    actorStates = setmetatable({}, { __mode = "k" })
    storageItemCursors = setmetatable({}, { __mode = "k" })
    scans, claims, quotaReservations, phases, ceremonies, ceremonyOrder = {}, {}, {}, {}, {}, {}
    burialOutcomes, burialOutcomeOrder, blockLog, blockLogSize = {}, {}, {}, 0
    pendingAmen = nil
    Disposal.urgentAt = {}
    Disposal.refusedTags, Disposal.refusedOrder = {}, {}
    lastProductionSpeechAt = -math.huge
    chopSession = { native = false, fallback = false }
    for key in pairs(metrics) do
        metrics[key] = type(metrics[key]) == "number" and 0 or nil
    end
    return true
end

-- Test seams: the harness drives session state and time-dependent speech.

function Production._ceremonyTopicForTests(actor, salt)
    return ceremonyTopic(actor, salt)
end

function Production._voiceForTests()
    return Disposal, speak
end

Production.register({ id = "fell_trees", family = "harvest", update = updateFell })
Production.register({ id = "saw_planks", family = "craft", update = updateSaw })
Production.register({ id = "dig_graves", family = "earthwork", update = updateDig })
Production.register({ id = "bury_bodies", family = "disposal", update = updateBury })
Production.register({ id = "collect_bodies", family = "disposal", update = Disposal.updateCollect })
Production.register({ id = "burn_bodies", family = "disposal", update = Disposal.updateBurn })
registerDialogue()

if not Custody.registered("production-tool", "SCProduction") then
    Custody.claim {
        name = "production-tool", owner = "SCProduction", marks = { "LF_ProductionToolKey" },
        check = Checks.productionToolCargo,
        variants = { foreign = Checks.productionToolForeign },
    }
end
if not Custody.registered("production-order", "SCProduction") then
    Custody.claim {
        name = "production-order", owner = "SCProduction", marks = { "LF_ProductionOrderId" },
        check = Checks.productionOrderCargo,
        variants = { presence = productionCargoMarked },
    }
end

return Production
