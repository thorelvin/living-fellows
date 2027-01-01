# Lines, conversations and scenes

| When you want | Use |
| --- | --- |
| A conversation with choices | `lf.dialogue.define`, then a Talk topic or `lf.dialogue.open` |
| One action in a person's menu | `lf.interactions.define` |
| One line from a person you know | `lf.people.say` |
| A pool of lines for the same cue | `lf.voice.extend` for a [built-in topic](../api/reference.md#topics), or `lf.voice.define` and `lf.voice.say` for your own |
| Several people speaking in turn | `lf.people.playScene` |
| A remark a companion can tell later | `lf.companions.remember` |

Follow the [writing rules](../api/style.md) for player-facing labels and lines. If a speaker is busy or still showing another line, let the next ordinary cue offer another chance.

## Give the player a choice

Define a conversation at file load. Each node shows text and offers choices that lead to another node or close the window. Record a decision in the choice's `run` function and return `true` to continue. The player can close the window without choosing.

For a line like “You brought {count} of {total}, {name}.”, supply the three entries in `values(id)`. Each conversation can use up to 32 named values. To update what the speaker says next, a choice can return `true, { count = 4 }`. To explain a locked choice, let `available(id)` return `false` and a short reason. Returning `false` alone hides it. See [Conversations](../api/conversations.md).

For a member of [your household](10-groups.md), set `dialogue` to the conversation's name. The extra menu choice uses your topic label, or the resident's name if you omit the topic. If both choices would say “Talk to Cal Price”, the extra one reads “Story – Talk to Cal Price”.

## Play several lines in order

Use `lf.people.playScene` when several lines should follow one another. Give each speaker a role and each line a beat, meaning one step in the sequence. A player beat is a thought. Danger, a new order or the player's Talk can stop a scene. The result has the reason and the number of the last beat played. Save the next number and pass it as `from` to carry on there.

Bring the people close before you start. A companion on a route or following the player's Move here order gives `person_busy`. Once the scene starts, the participants hold their positions and resume their orders afterwards. The first beat waits for them to settle, up to four seconds.

Use `lf.companions.remember` for a short remark from a recruited companion. The journal shows it, and the companion can tell it when the player asks what they remember.

See [Conversations](../api/conversations.md) and the [tested scene example](../api/people.md#play-a-scene).

## Ask about the creek

```lua
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.creek", name = "The Creek Road", version = "1.0", api = "1.0",
}
if not lf then return print("[Creek] " .. tostring(reason)) end

-- Saved, so the rest of your story can ask for it later.
local saved = assert(lf.save.data({ asked = false }))
local ok, why = lf.dialogue.define {
    name = "creek", start = "road",
    -- Puts the question in the ordinary talk menu.
    topic = { label = "Ask about the creek", under = "get_to_know" },
    nodes = {
        -- One node is one line from them and your answers to it.
        road = {
            text = "The creek washed out the road.",
            choices = {
                -- run happens on the click. Return true to go on to "next".
                { label = "Is there another way?", next = "bridge", run = function()
                    saved.asked = true
                    return true
                end },
                { label = "I'll stay here.", close = true },
            },
        },
        bridge = {
            text = "Try the footbridge by the mill.",
            choices = { { label = "Thanks.", close = true } },
        },
    },
}
if not ok then print("[Creek] " .. why) end
```

Change the place and the replies first. Start the topic from a nearby companion's Talk tab and ask for another way to see the footbridge reply and save the choice. Closing the window or choosing to stay leaves the saved value as it was.

To translate the topic label, set `label = { translate = "UI_YourName_AskCreek" }` in `topic`. In `42/media/lua/shared/Translate/EN/UI.json`, put the English text under the same key.

```json
{
    "UI_YourName_AskCreek": "Ask about the creek"
}
```

## Finish a scene after a break

```lua
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.gate", name = "The Open Gate", version = "1.0", api = "1.0",
}
if not lf then return print("[Gate] " .. tostring(reason)) end

-- nextBeat remembers which line comes next, in case the scene is cut short.
local saved = assert(lf.save.data({ nextBeat = 1, done = false }))
local beats = {
    { who = "first", say = "The back gate is open." },
    { who = "second", say = "I'll shut it before dark." },
}
-- A scene doesn't survive a load, so this isn't saved.
local running
assert(lf.events.on("game.ready", function() running = nil end))

local ok, why = lf.interactions.define {
    name = "gate", label = "Ask about the gate",
    available = function() return not saved.done and not running end,
    run = function(id)
        -- Find a second person for the talk.
        local other
        for _, candidate in ipairs(lf.companions.list()) do
            if candidate ~= id then
                other = candidate
                break
            end
        end
        if not other then
            print("[Gate] Bring two companions.")
            return
        end
        -- The names in "people" are the ones the lines use as "who".
        local handle, refusal = lf.people.playScene({
            people = { first = id, second = other }, beats = beats, from = saved.nextBeat,
        }, function(result)
            -- Called once at the end, whether they finished or not.
            running = nil
            saved.nextBeat = result.beat + 1
            saved.done = saved.nextBeat > #beats
            if result.reason then print("[Gate] " .. result.reason) end
        end)
        if not handle then
            print("[Gate] " .. refusal)
            return
        end
        running = handle
    end,
}
if not ok then print("[Gate] " .. why) end
```

Change the two lines first. Bring two companions close and choose the gate action from the first speaker's menu. If it stops after the first line, use the same menu again when it is safe to hear the second line.
