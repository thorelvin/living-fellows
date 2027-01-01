# Stories and the Notebook

## A whole small story

Someone arrives, the player makes a choice and the ending lasts. Most stories grow from this shape. Copy this file into [the starter](02-first-addon.md#create-two-files) to play it.

Ellen walks in and asks if she should go to her sister. Right-click her, open the talk and answer. If you tell her to go, she walks off and the Notebook closes the story once she is gone. If you ask her to stay, you can invite her to join.

```lua
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.ellen", name = "The Long Way Home", version = "1.0", api = "1.0",
}
if not lf then return print("[Ellen] " .. tostring(reason)) end

-- new, met, going, gone, staying or lost
local story = assert(lf.save.data({ stage = "new" }))
local ready = false

-- One page for each stage. The notebook always follows the saved stage.
local pages = {
    met = "Ellen is on her way to me. I should hear what she wants.",
    going = "I told Ellen to go and find her sister.",
    gone = "Ellen left to find her sister. I hope she makes it.",
    staying = "Ellen is staying. I can invite her to join me.",
    lost = "Ellen is gone. I won't hear from her again.",
}
local endings = { gone = "done", staying = "done", lost = "failed" }

local function writeNotebook()
    local entry = lf.quests.get("ellen")
    if not pages[story.stage] or (entry and entry.state ~= "open") then return end
    lf.quests.set("ellen", {
        title = "The long way home", text = pages[story.stage], giver = "Ellen Marsh",
    })
    if endings[story.stage] then lf.quests.finish("ellen", endings[story.stage]) end
end

-- She says yes only when she has decided to stay.
local function mayJoin() return story.stage == "staying" end
assert(lf.people.setCanRecruit("ellen", mayJoin))

-- Asks for her. update() sees when she is here.
local function askHerIn()
    local player = getSpecificPlayer(0)
    if not player then return end
    local request, why = lf.people.spawn {
        key = "ellen", how = "walk_in", recruited = false, stayGameHours = 48,
        at = { x = math.floor(player:getX()), y = math.floor(player:getY()), z = math.floor(player:getZ()) },
        identity = { gender = "female", forename = "Ellen", surname = "Marsh" },
        canRecruit = mayJoin,
    }
    if not request then print("[Ellen] " .. why) end
end

-- Read what is true now, then move the story on. This is safe to repeat.
local function update()
    if not ready then return end
    local id, fate = lf.people.find("ellen")
    if story.stage == "new" then
        if fate or (id and lf.people.get(id)) then
            story.stage = "met"
        elseif not id then
            askHerIn()
        end
    end
    if fate and (story.stage == "met" or story.stage == "going") then
        story.stage = story.stage == "going" and fate == "left" and "gone" or "lost"
    elseif id and story.stage == "going" then
        lf.people.leave(id)
    end
    writeNotebook()
end
-- Every half minute, and also when something happens. A missed event is no
-- trouble, because the next round finds it.
assert(lf.tasks.every { name = "story", intervalMs = 30000, lane = "background", run = update })
for _, name in ipairs({ "dialogue.closed", "person.left", "person.died" }) do
    assert(lf.events.on(name, update))
end
assert(lf.events.on("spawn.finished", function(event)
    if event.outcome == "spawned" then update() end
end))
assert(lf.events.on("game.ready", function()
    ready = true
    update()
end))

-- Makes the function for a choice: remember it and write it down.
local function decide(stage)
    return function()
        story.stage = stage
        writeNotebook()
        return true
    end
end

assert(lf.dialogue.define {
    name = "sister", start = "ask",
    topic = {
        label = "Ask where she's going", under = "get_to_know",
        available = function(id) return story.stage == "met" and id == lf.people.find("ellen") end,
    },
    nodes = {
        ask = {
            text = "My sister's two towns over. Would you go, if it was you?",
            choices = {
                { label = "Go. She'll be waiting.", next = "going", run = decide("going") },
                { label = "It's too far. Stay here.", next = "staying", run = decide("staying") },
                { label = "Let me think about it.", close = true },
            },
        },
        going = {
            text = "Then I'd better start while it's light.",
            choices = { { label = "Take care, Ellen.", close = true } },
        },
        staying = {
            text = "All right. Ask me along and I'll come.",
            choices = { { label = "I will.", close = true } },
        },
    },
})
```

- **The stage is the story.** Each choice saves a new `story.stage`. The Notebook, the menu and `mayJoin` all read it, so nothing else needs saving.
- **`update` can run at any time.** It looks up Ellen, compares that with the stage and moves on. The same code handles a failed arrival, a reload and an event you missed. A task can run before `game.ready`, so `ready` holds it back.
- **A refused arrival is asked again** every half minute, and so is a failed one, because `find` then returns nothing. The player may be in a locked house or on another floor, so the first tries can fail.
- **She can't leave while she is talking.** `lf.people.leave` returns `person_busy` until the conversation closes. The closing talk calls `update`, which asks again.
- **A finished Notebook entry stays finished.** Another `lf.quests.set` returns `quest_finished`. Keep the entry open until the ending is certain, or start a new one under another name.

To recruit Ellen, right-click her, choose **Talk to Ellen**, then **Ask about joining**. A person who may join but is never invited still leaves when `stayGameHours` runs out.

Next, read [The Courier](../../addons/examples/the-courier). It adds a trade, a walk and a written note to the same shape. Try your own version with the [checklist for a story](15-testing.md#play-a-small-story).

## Use the Notebook

Use `lf.quests.set` to write a Notebook entry when the player learns something worth remembering. Update the open entry under the same name as the next step changes. Call `lf.quests.finish(name, "done")` or use `"failed"` for a failed ending. `lf.quests.get(name)` returns `state = "dropped"` while a dropped entry is retained.

Keep the story stage in your save data. The Notebook tells the player what their character knows. A stage tells your code what to do when the player acts or the world reloads.

## Give the player time

Suppose a household can wait two game hours for a delivery. Register a `timer.finished` listener at file load. In the choice that accepts the job, call `lf.timers.start("delivery", 2)`. Save the new stage only if the call succeeds. If the player arrives in time, call `lf.timers.stop("delivery")` and record the delivery.

On reload, `lf.timers.get("delivery")` gives the hours left. Zero means the deadline passed and the finish is waiting. Starting it again would return `timer_name_taken`. A missing timer returns `nil, "timer_not_found"`.

In your listener, check `event.name` and the saved stage. The finish arrives once even if the add-on was absent at the deadline. Use `event.hoursLate` to decide how things changed in the meantime. The name is already free inside the callback.

## Offer a choice at the start

Follow [Til Death Us Do Part](02-first-addon.md#inside-til-death-us-do-part) from the Solo setup screen to Kate's upstairs bedroom. Look at [the story file](../../addons/examples/til-death-us-do-part/42/media/lua/shared/LFHomeStory.lua) alongside this chapter.

Register your story with `lf.scenarios.define` at file load. Follow the [writing rules](../api/style.md) for its label and description. In a supported new Solo game, the player can open **Story** beside the starting location. **Normal play** is the default. The preview shows how many people join and which settings the story turns off.

Living Fellows rechecks the story and the final companion limit when the world starts. In `game.ready`, read both results of `lf.scenarios.current()`. An ordinary story accepted from Solo setup keeps the usual starting location. The owner gets its local story name and `"chosen"`. If you supplied `run`, it ran before `game.ready`. **Normal play** gives `nil, "none"`.

If setup couldn't offer the choice or the story no longer fits, the game can pause to ask in the world. A new question requires an available story and a world within its first game hour with no Living Fellows save data. The state is then `waiting`. An ordinary story chosen here runs its opening when the player answers.

If the story needs a particular room, [add a required house](../api/story-starts.md#require-a-house). The player sees the place name before choosing. The game must load the house to check for enough space and a safe way out. In `game.ready` you'll still see `nil, "waiting"`. Use `how = "appear"` for these companions and keep their keys free. Living Fellows calls `run` once the player reaches the approved room and the answer is saved.

Each house story gets one try when the world is new. If the check fails or the player reloads during the trip, the game tries to take them back to their usual start. Once back, they can choose another available story or **On your own**.

Listen for `scenario.started` to learn when all the starting arrivals have settled, including any failures. Read each person's `key` and `outcome` in `event.people`. A saved answer wins on reload. The opening callback doesn't repeat.

To pause random Living Fellows households during the opening, add `content = { households = false }` to the definition. Your own family can still arrive if the player's Sandbox settings and the house allow it. Later, `lf.content.set("households", true)` hands that choice back to the player. Check the return value before continuing. Reading `lf.content.get("households")` can still give `false` if the player turned households off.

Only the chosen story's owner can change these settings. The world remembers later changes. Removing the story restores normal play until the story returns. See [the twelve settings and EMMA warning](../api/story-starts.md#pause-features-for-the-chosen-story) before disabling the terminal.

For a story that can begin in an existing save, give the player a way to start it in the world. [The Last Nurse](../../addons/examples/the-last-nurse) requests Sarah’s visit at `game.ready`. She walks in without adding a story to the starting-location screen. See [The Notebook](../api/quests.md) and [Story starts](../api/story-starts.md).

## Help a companion with a broken leg

Suppose a neighbour needs help getting out of the house. Add `fracture = "left"` or `fracture = "right"` to their entry in the story's `people` list. Let them appear in place. Explain the injury in the story description so the player knows why the neighbour can't follow.

For an awake patient on a mattress, add a [bed point](../api/story-starts.md#rest-awake-on-a-bed) to the same entry. In Example 1, Kate's bed is at `{ x = 10746, y = 9412, z = 1 }`. Keep a clear floor position beside it so she can receive help if the bed is unusable.

Give the player space to help. Both people need empty hands. Stand beside the companion, let the current action finish and right-click them.

- To move them before treatment, choose **Carry**. Walk carefully, stop on clear, level ground and choose **Set down**.
- To treat them at rest, open **Medical Check**. Use a splint on the broken lower leg.
- Once the splint supports the leg, choose **Help walk**. Wait for the companion to get into position. Right-click a clear spot on the same floor and choose **Walk here together**. The two turn on the spot first if needed, then walk in a straight line. Doorways and stairs are too narrow to walk side by side, so plan a carry there. Leave room for both people and choose a spot 1 to 12 tiles away, measured between square centres. Come to a stop and choose **Stop helping** when you're done.

The player can also carry a companion who has a splint. Plan the opening around short, clear stretches. The neighbour still needs help to move after treatment. If the two lose contact, check on the companion before trying again.

For a hint that changes with treatment, [read the injury](../api/people.md#read-a-starting-injury) after the companion arrives. You could suggest finding a splint while `mobility` is `"down"` and walking together when it becomes `"assisted"`. Allow for times when no reading is available.

## Offer help from your add-on

[A Steady Hand](../../addons/examples/steady-hand) adds **Offer a lift** and **Offer an arm** to a companion’s menu. If you adapt it, let the player choose a person first. Check `lf.people.rescueStatus(id)` and offer `lf.people.carry(id)` or `lf.people.assist(id)` from the menu action. A return value of `true` means the player can see the card. Give them time to answer.

Once `rescue.changed` reports `ready` for an assisted walk, the player can pick a destination. The example asks for one short stretch with `lf.people.walkWith(id, target)`. The card shows where the pair would go. After `arrived`, the player can choose another spot or ask to stop with `lf.people.setDown(id)`.

If the player declines, leave the choice open for later. On reload, check the companion again before offering help. Read [how to follow an offer](../api/people.md#follow-a-request) for the other possible outcomes.

## Update a note in three stages

Follow the [writing rules](../api/style.md) for the title and hints the player will read.

```lua
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.shed-note", name = "Find the Shed", version = "1.0", api = "1.0",
}
if not lf then return print("[Shed] " .. tostring(reason)) end

local saved = assert(lf.save.data({ stage = 1 }))
-- The places, in order. Change them to your own map. Each has one hint.
local stops = {
    { x = 10620, y = 9800, z = 0, radius = 3 },
    { x = 10630, y = 9800, z = 0, radius = 3 },
}
local hints = { "Look for the fence.", "Follow the fence to the shed." }

local function update()
    local entry = lf.quests.get("shed")
    -- Done, or dropped by the player. Leave it closed.
    if entry and entry.state ~= "open" then return end
    local ok, why
    if saved.stage == 3 then
        ok, why = lf.quests.finish("shed", "done")
    else
        local point = stops[saved.stage]
        ok, why = lf.quests.set("shed", {
            title = "Find the shed", text = hints[saved.stage], canDrop = true,
            at = { x = point.x, y = point.y, z = point.z },
        })
    end
    if not ok then
        print("[Shed] " .. why)
        return
    end
    local stop = stops[saved.stage]
    if not stop then return end

    local handle
    -- Watch only the next stop. Arriving there moves the quest on.
    handle, why = lf.places.watch(stop, function()
        local current = lf.quests.get("shed")
        lf.places.unwatch(handle)
        if not current or current.state ~= "open" then return end
        saved.stage = saved.stage + 1
        update()
    end)
    if not handle then print("[Shed] " .. why) end
end
assert(lf.events.on("game.ready", update))
```

Put the two stops on reachable squares far enough apart that their circles do not touch. Enter each circle from outside after its watch starts. The Notebook points to the fence, then the shed, then shows the entry as done. The example leaves a retained dropped entry alone on reload.
