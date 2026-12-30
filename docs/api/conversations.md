<!-- SPDX-License-Identifier: MIT -->

# Conversations

Define a conversation while Lua loads. Each choice goes to a named node or closes the conversation. The kit checks that every node is reachable from `start`, each destination exists and each line fits.

```lua
local API = require "LivingFellowsAPI"
local lf = assert(API.addon {
    id = "example.conversations", name = "Back Road", version = "1.0", api = "1.0",
})

assert(lf.dialogue.define {
    name = "back_road",
    start = "greeting",
    topic = { label = "Ask about the back road", under = "get_to_know" },
    nodes = {
        greeting = {
            text = "The lane behind the shed is still open.",
            choices = {
                { label = "Which way?", next = "directions" },
                { label = "Thanks.", close = true },
            },
        },
        directions = {
            text = "Stay by the fence until you reach the road.",
            choices = { { label = "I will.", close = true } },
        },
    },
})
```

Attach a `topic` to offer the conversation in a companion's Talk tab or in the menu of your own Folk and strangers. Call `lf.dialogue.open(id, name)` from an in-world interaction to open it directly. The speaker must be nearby on the same floor and safe to talk.

For a companion who cannot walk alone, stand beside them while they rest on level ground. They answer without getting up. The conversation needs a clear connection at speaking distance. During a carry, assisted walk or treatment, wait until the person is resting again. Moving away or losing access closes the conversation.

For a household, set `dialogue = "supplies"` on an unrecruited member and define the matching conversation. Their menu keeps its usual actions and adds your topic label. Without one, Living Fellows uses the resident's name. If the two choices would both say “Talk to Cal Price”, the extra one reads “Story – Talk to Cal Price”. A household conversation is specific to that member. Bandits have no such option.

Use `{count}` in a line, choice label or reason. Supply up to 32 names with printable text or finite numbers. The optional `values(id)` function runs once at opening. In `lf.dialogue.open(id, "supplies", { values = { count = 3 } })`, the explicit count takes priority.

Supply all the names used by the conversation, including later nodes. If a line needs an unknown name, opening returns `false, "dialogue_value_missing"` and the name. Use `{{` and `}}` for literal braces. An inserted value stays literal. Each expanded line and label must still fit 189 UTF-8 bytes.

`available(id)` is a read-only check. Return `true` to allow a choice, `false` to hide it, or `false` and a short reason to show it grey. A grey choice cannot run. Living Fellows checks an enabled choice again when clicked. A bad value in a dynamic reason closes the talk as an error.

Put side effects in `run(id)`. Return `true` to proceed, or `true, { count = 4 }` to change just that value for the next lines. A refusal keeps the node open and refreshes the choices.

A conversation ends when a choice closes it, the player closes it, danger arrives, someone moves out of range, leaves or dies, or the add-on is disabled. A failed choice callback closes it too. Listen for `dialogue.closed` if you need to react. Save story progress independently of the current node.

See [Timing and recovery](timing.md) for route and escort timing.

Use either `say` or `dialogue` at a companion route stop or an escort arrival. A line is spoken once. An open conversation holds a route until it closes. A placed Folk route can say a line at a stop. A Folk menu choice can open a named conversation instead of running a choice callback.

`lf.player.think(text)` shows a short thought over the player. `lf.player.hurt(wounds)` can apply a bounded scratch, laceration or pain for an encounter. Use them after `game.ready`. See the reference for health, bleeding and cooldown limits.

[The Last Nurse](../../addons/examples/the-last-nurse) shows how to turn an author's question and replies into a conversation that opens recruitment.

[Complete kit fixture](../../tests/api/fixtures/guide/conversations/42/media/lua/shared/LFGuideConversations.lua) · [API reference](reference.md)
