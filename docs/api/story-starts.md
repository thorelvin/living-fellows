<!-- SPDX-License-Identifier: MIT -->

# Story starts

Define a story start while Lua loads. Living Fellows asks once in a world that has no Living Fellows save document and is within one game hour of its own starting time. The question returns after reload if the player has yet to choose.

```lua
local API = require "LivingFellowsAPI"
local lf = assert(API.addon {
    id = "example.story-starts", name = "Leave Together", version = "1.0", api = "1.0",
})

assert(lf.scenarios.define {
    name = "leave_together",
    label = "Leave together",
    description = "A neighbour joins you for the walk out.",
    people = {
        {
            key = "neighbour",
            identity = { gender = "female" },
            appearance = { outfit = "Farmer" },
            kit = { "Base.Bandage" },
        },
    },
})
```

The answer is saved before an optional `run({ name = ... })` callback. Use that callback for one-time work and `lf.scenarios.current()` to read the answer later. The owner sees the local name and other add-ons see the qualified ID. An unanswered question reads `waiting`.

Bring up to four starting companions. The default `how = "appear"` uses a safe square near the player. `"walk_in"` uses a walk-in arrival. A story above the player's companion limit is listed with an explanation and cannot be chosen. Pending people retry for one in-game day, across reloads.

Listen for the owner-only `scenario.started` after all the arrivals settle. Use the person keys with `lf.people.find` when you need an ID again. People who joined stay when you remove the add-on. The saved answer remains.

## Pause features for the chosen story

To give the opening scene a quiet hour, add `content = { strangeFolk = false, bandits = false }` to the story definition. The player can see which settings the story turns off before choosing. Omit anything you want to leave alone. Registering a story changes nothing in a world where the player chooses another start.

When the quiet hour ends, call `lf.content.set("strangeFolk", true)` and `lf.content.set("bandits", true)`. Check the first return value of each call. A successful change returns `true`. A failed write returns `false, "save_storage_unavailable"` and leaves the previous choice in effect. Retry before advancing the stage that depends on it.

A setting released with `true` follows the player’s Sandbox choice. Check `lf.content.get("bandits")` to read that individual switch. The Boolean `false` means it is off. A refused read returns `nil` and a reason. A different add-on, or one without a selected story, receives `scenario_not_chosen`. An inactive handle returns `api_unavailable`. An unknown setting returns `content_name_invalid` at runtime or `scenario_invalid` and a path such as `content.bandit` in a draft. Use Boolean values. Any other value at runtime returns `content_value_invalid`.

| Setting | What turning it off pauses |
| --- | --- |
| `strangeFolk` | New random Living Fellows Strange Folk |
| `survivors` | Ordinary independent survivor encounters |
| `firstMeeting` | The guaranteed first visitor |
| `households` | New random Living Fellows households |
| `bandits` | New random Living Fellows bandit camps |
| `emma` | The entire computer terminal and its services |
| `lockedComputers` | Ordinary lock rolls on newly opened computers |
| `rareComputers` | Discovery of unusual computers |
| `diaries` | New diary writing |
| `nicknames` | Giving, clearing and displaying companion nicknames |
| `famousNames` | New famous namesakes and recognition |
| `intrusiveThoughts` | Intrusive thoughts and their replies |

Existing people, diary pages, stored names and computer records stay in the save. The five arrival switches only affect Living Fellows’ own arrivals. Authored groups, Strange Folk and starting companions still use their usual placement rules and the player's settings. A switch being on does not guarantee an arrival.

**Warn the player before turning off EMMA.** The terminal closes, taking away camp reports and help, radio watch controls, Power Night, maintenance, file and lock recovery, and grid radio actions. Ordinary camp jobs continue. Newly discovered unusual computers can have their own locks independently of the ordinary lock roll.

Each world remembers the chosen story’s last restrictions. Removing or disabling that story gives control back to the player. If the same story returns, its saved choices resume. Read them after `game.ready`. Reapplying the opening settings on every load would overwrite the player’s progress.

[Complete kit fixture](../../tests/api/fixtures/guide/story-starts/42/media/lua/shared/LFGuideStoryStarts.lua) · [API reference](reference.md)
