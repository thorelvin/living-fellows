-- SPDX-License-Identifier: MIT
-- Every definition the bench makes, at file load while registration is
-- open, and the refusals only file load can show. Each result is kept in
-- LFApiTestBench.load for the rows in LFApiTestBenchCases.lua to check.
-- Definitions only act on the bench's own people, or while a bench test
-- has armed them, so the bench stays out of normal play.
local B = LFApiTestBench
local lf, lf2 = B.lf, B.lf2

local function record(name, ...)
    local value, reason, path = ...
    B.load[name] = { ok = value ~= nil and value ~= false, value = value, reason = reason, path = path }
    return value
end

-- A callback reports to the running test through B.hooks.
B.hooks = {}
local function hook(name, ...)
    local fn = B.hooks[name]
    if fn then return fn(...) end
end
B.hook = hook

-- Voice -----------------------------------------------------------------
B.topic = record("voice.define", lf.voice.define("hello", { common = {
    "Testing, testing. You hear me fine?",
    "Checking in. Everything holds so far.",
} }))
record("voice.define:bad", lf.voice.define("Bad Name", { common = { "Never queued." } }))
-- A plain in-world line in a quiet stock topic.
record("voice.extend", lf.voice.extend("ambient.fog", { common = {
    "Fog's thick enough to lose a hand in.",
} }))
record("voice.extend:bad", lf.voice.extend("no.such.topic", { common = { "Never queued." } }))
B.definitionsAtLoad = lf.definitions.list()

-- Events ----------------------------------------------------------------
for _, name in ipairs(B.eventOrder) do
    record("events.on:" .. name, lf.events.on(name, function(payload)
        if name == "game.ready" then
            B.questAtReady, B.questAtReadyReason = lf.quests.get("bench-entry")
        end
        B.noteEvent(name, payload)
    end))
end
record("events.on:unknown", lf.events.on("no.such.event", function() end))
record("events.on:callback", lf.events.on("game.ready", 5))
if lf2 then
    record("events.on2:order.changed", lf2.events.on("order.changed", function() B.heard2 = true end))
    for _, name in ipairs({ "place.entered", "place.left" }) do
        record("events.on2:" .. name, lf2.events.on(name, function()
            B.placeLeak = name
            B.set("lf.places.watch", "fail", name .. " reached the second add-on")
        end))
    end
end

-- Tasks -----------------------------------------------------------------
record("tasks.every", lf.tasks.every { name = "beat", intervalMs = 1000, lane = "background",
    run = function() B.beats = B.beats + 1 end })
record("tasks.every:bad", lf.tasks.every { name = "too_fast", intervalMs = 10, lane = "background",
    run = function() end })

-- Save ------------------------------------------------------------------
-- The bench keeps save.data; the second add-on keeps a save.section.
record("save.data:bad", lf.save.data(5))
record("save.data:function", lf.save.data({ run = function() end }))
B.saved = record("save.data", lf.save.data({ runs = 0, token = "", seen = {} }))
record("save.data:again", lf.save.data({ other = 1 }))
record("save.section:after-data", lf.save.section { depth = 1, entries = 4,
    capture = function() return {} end, restore = function() end })
if lf2 then
    B.saved2 = { runs = 0, token = "" }
    record("save.section:bad", lf2.save.section { depth = 99, entries = 4,
        capture = function() return {} end, restore = function() end })
    record("save.section", lf2.save.section { depth = 1, entries = 8,
        capture = function() return { runs = B.saved2.runs, token = B.saved2.token } end,
        restore = function(data)
            B.restored2 = data
            B.saved2 = { runs = 0, token = "" }
            if type(data) == "table" then
                B.saved2.runs, B.saved2.token = tonumber(data.runs) or 0, tostring(data.token or "")
            end
        end })
    record("save.section:again", lf2.save.section { depth = 1, entries = 4,
        capture = function() return {} end, restore = function() end })
end

-- Camp work: the job and the activity are offered only while a bench test
-- has armed them.
record("jobs.define", lf.jobs.define {
    -- Any resident on duty may take it.
    name = "look_around", label = "Bench: look around", affinity = { generalist = 5, guard = 5, builder = 5,
        quartermaster = 5, medic = 5, farmer = 5, angler = 5, trapper = 5, forager = 5, chef = 5,
        woodcutter = 5, corpsekeeper = 5, maintainer = 5 },
    intervalMs = 30000, limit = 1, retryMs = 30000,
    plan = function(camp)
        if not B.armed.job or type(camp) ~= "table" or not camp.active then return nil end
        return { target = { camp = camp.id }, steps = { { "pose", "look_around", 2000 } } }
    end,
    finish = function(run, outcome) hook("job_finish", run, outcome) end,
})
record("jobs.define:bad", lf.jobs.define {
    name = "bad_job", label = "Bad", affinity = {}, intervalMs = 30000, limit = 1, retryMs = 30000,
    plan = function() end,
})
B.jobAtLoad = lf.definitions.get("jobs", "look_around")
-- A standing spot where the resident already is: no free chair needed. High
-- priority: a resident takes it over television and ordinary reading.
record("downtime.define", lf.downtime.define {
    name = "stretch", label = "Bench: stretch", family = "habits", place = "point", pose = "work_hands",
    durationMs = 3000, cooldownMs = 600000, priority = "high",
    candidate = function(id)
        if B.armed.downtime ~= true or B.armed.job then return nil end
        local resident = lf.companions.get(id)
        if not resident or not resident.x then return nil end
        -- How often Living Fellows asked, shown on the row while it waits.
        B.downtimeAsked = (B.downtimeAsked or 0) + 1
        B.downtimeAskedBy = B.downtimeAskedBy or {}
        B.downtimeAskedBy[id] = true
        return { x = math.floor(resident.x), y = math.floor(resident.y), z = math.floor(resident.z) }
    end,
    finish = function(id, outcome) hook("downtime_finish", id, outcome) end,
})
record("downtime.define:bad", lf.downtime.define {
    name = "bad_downtime", label = "Bad", family = "no_such_family", place = "seat", pose = "work_hands",
    durationMs = 3000, cooldownMs = 600000, candidate = function() end,
})
record("downtime.define:bad-priority", lf.downtime.define {
    name = "bad_priority", label = "Bad", family = "habits", place = "seat", pose = "work_hands",
    durationMs = 3000, cooldownMs = 600000, priority = 90, candidate = function() end,
})
record("supplies.define", lf.supplies.define {
    name = "bench_supplies", label = "Bench supplies", items = { "Base.Pencil", "Base.Notebook" },
})
record("supplies.define:bad", lf.supplies.define { name = "bad_supplies", label = "Bad", items = {} })

-- Quinn Bench has a background, skills and a starting relationship.
local quinn = {
    name = "quinn",
    identity = { forename = "Quinn", surname = "Bench", gender = "female", personality = "practical" },
    appearance = { outfit = "Farmer" },
    where = { roomContains = { "kitchen" } },
    moves = "post",
    lines = {
        greet = { "Don't mind me. I'm just here to see if things work." },
        checked = { "Asked and answered. Somebody's keeping notes." },
    },
    menu = {
        { name = "ask", label = "Ask how the testing is going",
            run = function(story) hook("folk_menu", story); return { say = "checked" } end },
    },
    canRecruit = function() return true end,
}
quinn.identity.background = "carpenter"
quinn.skills = { Doctor = 2 }
quinn.relationship = { trust = 20, bond = 5 }
record("folk.define", lf.folk.define(quinn))
-- The game's perk ID for Carpentry is Woodwork; the shown name is refused.
record("folk.define:bad", lf.folk.define {
    name = "bad_folk", identity = { forename = "Bad", surname = "Folk", gender = "male" },
    appearance = { outfit = "Farmer" }, where = { roomContains = { "kitchen" } }, moves = "post",
    skills = { Carpentry = 2 },
})

-- A placed Folk: Ward Bench keeps a fixed home in Rosewood, far
-- from where bench runs happen, so a run only reads the definition back.
record("folk.define:placed", lf.folk.define {
    name = "ward", identity = { forename = "Ward", surname = "Bench", gender = "male" },
    appearance = { outfit = "Farmer" }, moves = "post",
    where = { at = { x = 8125, y = 11640, z = 0 }, radius = 6 },
})
-- A radius past 30 squares is refused.
record("folk.define:placed:bad", lf.folk.define {
    name = "bad_ward", identity = { forename = "Bad", surname = "Ward", gender = "male" },
    appearance = { outfit = "Farmer" }, moves = "post",
    where = { at = { x = 8125, y = 11640, z = 0 }, radius = 31 },
})
-- A placed Folk on a route: Rhoda Bench walks a round of three
-- points by Ward's house from 7 to 19, far from bench runs.
record("folk.define:route", lf.folk.define {
    name = "rhoda", identity = { forename = "Rhoda", surname = "Bench", gender = "female" },
    appearance = { outfit = "Farmer" }, moves = "route",
    where = { at = { x = 8125, y = 11650, z = 0 }, radius = 8 },
    route = { points = {
        { x = 8125, y = 11650, z = 0, wait = 10, emote = "wavehi" },
        { x = 8130, y = 11650, z = 0, say = "Fence holds." },
        { x = 8130, y = 11655, z = 0 },
    }, hours = { from = 7, to = 19 } },
})
-- A route point past the home's radius is refused.
record("folk.define:route:bad", lf.folk.define {
    name = "bad_rhoda", identity = { forename = "Bad", surname = "Rhoda", gender = "female" },
    appearance = { outfit = "Farmer" }, moves = "route",
    where = { at = { x = 8125, y = 11650, z = 0 }, radius = 8 },
    route = { points = { { x = 8125, y = 11650, z = 0 }, { x = 8140, y = 11650, z = 0 } } },
})

-- Add-on households. The Bench family keeps a placed home in
-- Rosewood, far from bench runs, so a run reads them back waiting. Orville
-- brings his own tools (a kit replaces LF's gear, so a household that
-- barricades lists a hammer, planks and nails); Edna her own pistol.
record("groups.define", lf.groups.define {
    name = "benchers", kind = "household", label = "The Bench Family",
    members = {
        { identity = { forename = "Orville", surname = "Bench", gender = "male", background = "carpenter" },
            kit = { "Base.Hammer", "Base.Plank", "Base.Plank", "Base.Nails" }, skills = { Woodwork = 2 } },
        { identity = { forename = "Edna", surname = "Bench", gender = "female", personality = "practical" },
            weapon = { type = "Base.Pistol", loaded = true, ammo = 12 }, relationship = { trust = 10 } },
        { identity = { gender = "female" } },
    },
    where = { at = { x = 8100, y = 11600, z = 0 }, radius = 12 }, protect = "building",
})
-- A random household that never comes (first day 1000000): read back with no home.
record("groups.define:random", lf.groups.define {
    name = "drifters", kind = "household", firstDay = 1000000,
    members = { { identity = { gender = "male" } }, { identity = { gender = "male" } } },
})
-- An add-on bandit camp that never comes (first day
-- 1000000): read back waiting, hostile, at its home. Its leader's shotgun
-- would make it an armed camp.
record("groups.define:camp", lf.groups.define {
    name = "bench_gang", kind = "bandits", label = "The Bench Gang", firstDay = 1000000,
    members = {
        { identity = { forename = "Rex", surname = "Bench", gender = "male" },
            weapon = { type = "Base.Shotgun", loaded = true, ammo = 4 } },
        { identity = { gender = "female" }, kit = { "Base.BaseballBat" } },
    },
    where = { at = { x = 8050, y = 11700, z = 0 }, radius = 18 },
})
-- A household has one to four people; five are refused.
local crowd = {}
for index = 1, 5 do crowd[index] = { identity = { gender = index % 2 == 0 and "female" or "male" } } end
record("groups.define:bad", lf.groups.define { name = "crowd", kind = "household", members = crowd })

-- Behaviour, menus and the timed action -----------------------------------
B.timed = { startCalls = 0 }   -- the idle behavior's runs
B.held = { startCalls = 0 }    -- the hold order's runs
B.PAUSE_TRIES = 3

-- A short timed action of the bench's own, built the first time it runs. It
-- reports to the table it was made for (B.timed or B.held).
function B.newPause(actor, report)
    if not B.Pause then
        if type(ISBaseTimedAction) ~= "table" then pcall(require, "TimedActions/ISBaseTimedAction") end
        if type(ISBaseTimedAction) ~= "table" then return nil end
        local Pause = ISBaseTimedAction:derive("LFApiTestBenchPause")
        function Pause:isValid() return true end
        function Pause:update() end
        function Pause:start() self.report.begun = true end
        function Pause:stop()
            self.report.stopped = true
            ISBaseTimedAction.stop(self)
            hook("pause_done", self.report)
        end
        function Pause:perform()
            self.report.performed = true
            ISBaseTimedAction.perform(self)
            hook("pause_done", self.report)
        end
        function Pause:new(character, target)
            local action = ISBaseTimedAction.new(self, character)
            action.report = target
            action.maxTime = 60
            action.stopOnWalk, action.stopOnRun, action.stopOnAim = false, false, false
            return action
        end
        B.Pause = Pause
    end
    return B.Pause:new(actor, report)
end

record("behaviors.define", lf.behaviors.define {
    name = "pause", tier = "idle", intervalMs = 1000,
    propose = function(id, context)
        if id ~= B.personId("hand") then return nil end
        -- The hold order hands its data in: pause again each time, as held.
        if type(context.data) == "table" and context.data.hold then
            return { action = B.id .. ":pause", data = { hold = true } }
        end
        if not B.armed.behavior then return nil end
        -- Living Fellows asks again once the last action is over. Any command
        -- to the companion ends it, and one that had not begun yet never
        -- reaches stop: offer the pause again, a few times.
        if B.timed.startCalls >= B.PAUSE_TRIES then
            hook("pause_done", B.timed)
            return nil
        end
        B.timed.context = context
        return { action = B.id .. ":pause", data = { n = 1 } }
    end,
})
record("behaviors.define:bad", lf.behaviors.define {
    name = "bad_behavior", tier = "never", intervalMs = 1000, propose = function() end,
})
record("timedActions.define", lf.timedActions.define {
    name = "pause",
    start = function(actor, kit, data)
        local timed = (type(data) == "table" and data.hold) and B.held or B.timed
        timed.startCalls, timed.data = timed.startCalls + 1, data
        local action = B.newPause(actor, timed)
        if not action then
            timed.why = "ISBaseTimedAction is missing"
            hook("pause_done", timed)
            return false
        end
        local queued, detail = kit.queueTrackedWork(action)
        timed.queued, timed.queueDetail = queued, detail
        if not queued then hook("pause_done", timed) end
        return queued, detail
    end,
})
record("timedActions.define:bad", lf.timedActions.define { name = "bad_action" })
record("interactions.define", lf.interactions.define {
    name = "check", label = "Bench check",
    available = function(id) return id ~= nil and id == B.personId("hand") end,
    run = function(id) hook("interaction", id) end,
})
record("interactions.define:bad", lf.interactions.define { name = "bad_interaction", label = "Bad" })
record("orders.define", lf.orders.define {
    name = "hold", label = "Bench: hold here", menu = "person",
    available = function(id) return id ~= nil and id == B.personId("hand") end,
    payload = function() return { from = "menu" } end,
    apply = function(id, payload, context)
        hook("order_apply", id, payload, context)
        return { behavior = B.id .. ":pause", data = { hold = true } }
    end,
})
record("orders.define:bad", lf.orders.define {
    name = "bad_order", label = "Bad", menu = "sky", available = function() return false end,
    apply = function() end,
})
record("targets.define", lf.targets.define { name = "ignore", modDataKey = "LFApiTestBench.ignore", rule = "ignore" })
record("targets.define:bad", lf.targets.define { name = "bad_rule", modDataKey = "LFApiTestBench.bad", rule = "nope" })
-- Other mods' NPCs. The bench marks no zombies, so
-- status reads none; a blank key and a third definition are refused.
record("npcs.define", lf.npcs.define { name = "watchers", modDataKey = "LFApiTestBench.npc",
    hostileKey = "LFApiTestBench.hostile" })
record("npcs.define:bad", lf.npcs.define { name = "bad_npc", modDataKey = "" })
record("npcs.define:second", lf.npcs.define { name = "traders", modDataKey = "LFApiTestBench.trader" })
record("npcs.define:again", lf.npcs.define { name = "third", modDataKey = "LFApiTestBench.third" })

-- Story starts: asked once in a brand-new world. The two stories turn
-- off different features. An explicit true leaves the player's choice.
record("scenarios.define", lf.scenarios.define { name = "bench_story", label = "Bench: with Robin",
    description = "Robin Bench has been with you since this morning. A test story.",
    content = { intrusiveThoughts = false },
    people = { { key = "robin", identity = { forename = "Robin", surname = "Bench", gender = "female" },
        kit = { "Base.BaseballBat" }, relationship = { trust = 20 } } },
    run = function(context)
        B.storyRan = context
        hook("scenario_run", context)
    end })
record("scenarios.define:bad", lf.scenarios.define { name = "bad_story", label = "Bad" })
record("scenarios.define:field:bad", lf.scenarios.define { name = "bad_field", label = "Bad",
    description = "An unknown setting.", content = { unknown = false } })
record("scenarios.define:value:bad", lf.scenarios.define { name = "bad_value", label = "Bad",
    description = "Only booleans are allowed.", content = { diaries = "off" } })
record("scenarios.define:alone", lf.scenarios.define { name = "bench_alone", label = "Bench: on your own",
    description = "Nobody comes with you. A test story without people.",
    content = { diaries = false, nicknames = true },
    run = function(context) B.storyRan = context end })
record("scenarios.define:again", lf.scenarios.define { name = "third_story", label = "Third",
    description = "One more than an add-on may have." })

-- Conversations ---------------------------------------------------------------
do
    B.dialogueRuns = 0
    record("dialogue.define", lf.dialogue.define { name = "chat", start = "hello", nodes = {
        hello = { text = { "Testing, testing.", "Pick anything. It all gets written down." }, choices = {
            { label = "Go on", next = "more", run = function()
                B.dialogueRuns = B.dialogueRuns + 1
                return true
            end },
            { label = "Leave", close = true },
        } },
        more = { text = "That's the second page. Nothing else to it.", choices = {
            { label = "Done", close = true },
        } },
    } })
    -- A topic: in the bench companion's Talk tab under Check in, and in the
    -- bench stranger's right-click menu. Shown on those two only.
    record("dialogue.define:topic", lf.dialogue.define { name = "topic", start = "a", nodes = {
        a = { text = "You picked the bench topic. That's the whole test.", choices = {
            { label = "Leave", close = true },
        } },
    }, topic = { label = "Ask about the testing", under = "check_in",
        available = function(id)
        return id ~= nil and (id == B.personId("hand") or id == B.personId("stranger"))
    end } })
    record("dialogue.define:bad", lf.dialogue.define { name = "bad_chat", start = "nowhere", nodes = {
        hello = { text = "Never shown.", choices = { { label = "Leave", close = true } } },
    } })
end
