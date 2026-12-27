# Lines, conversations and scenes

Use a [voice topic](18-reference.md#topics) for a pool of companion lines that fit the same cue. For example, extend a built-in greeting with one more line. Use `lf.people.say` for a specific line from a person you already have. If the speaker is in a scene or still showing another line, let the next ordinary cue offer another chance.

## Give the player a choice

Define a conversation at file load with `lf.dialogue.define`. A conversation has nodes, the parts the player can read or choose between. Open it when the story is ready or let the player start it from Talk. Record a decision in the choice handler. The player can close the window without choosing.

## Play several lines in order

Use `lf.people.playScene` when several lines should follow one another. Give each speaker a role and each line a beat, meaning one step in the sequence. A player beat is a thought. Danger, a new order or the player's Talk can stop a scene. The result has the reason and the number of the last beat played. Save the next number and pass it as `from` to carry on there.

Bring the people close before you start. They stop and stay until the scene ends, then carry on with their orders. The first line waits for them to stop, up to four seconds.

Use `lf.companions.remember` for a short remark from a recruited companion. The journal shows it, and the companion can tell it when the player asks what they remember.

Read every line aloud as someone in Kentucky in July 1993. Keep it short, use metres for distance and write a matching clean line when the original uses profanity. Check the [writing rules](../api/style.md) before adding translations. See [Conversations](../api/conversations.md) and the [tested scene example](../api/people.md#play-a-scene).

## Ask about the creek

```lua
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.creek", name = "The Creek Road", version = "1.0", api = "1.4",
}
if not lf then return print("[Creek] " .. tostring(reason)) end

local saved = assert(lf.save.data({ asked = false }))
local ok, why = lf.dialogue.define {
    name = "creek", start = "road",
    topic = { label = "Ask about the creek", under = "get_to_know" },
    nodes = {
        road = {
            text = "The creek washed out the road.",
            choices = {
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

Change the place and the replies first. Start the topic from a nearby companion's Talk tab and ask for another way to see the footbridge reply and save the choice. Closing the window or choosing to stay leaves that choice unset.


## Finish a scene after a break

```lua
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.gate", name = "The Open Gate", version = "1.0", api = "1.4",
}
if not lf then return print("[Gate] " .. tostring(reason)) end

local saved = assert(lf.save.data({ nextBeat = 1, done = false }))
local beats = {
    { who = "first", say = "The back gate is open." },
    { who = "second", say = "I'll shut it before dark." },
}
local running
assert(lf.events.on("game.ready", function() running = nil end))

local ok, why = lf.interactions.define {
    name = "gate", label = "Ask about the gate",
    available = function() return not saved.done and not running end,
    run = function(id)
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
        local handle, refusal = lf.people.playScene({
            people = { first = id, second = other }, beats = beats, from = saved.nextBeat,
        }, function(result)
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
