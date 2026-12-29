<!-- SPDX-License-Identifier: MIT -->

# Story starts

Define a story start while Lua loads. Give the player a short label and a description that explains the premise and any location the story depends on. The player keeps their usual starting location.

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

## When the player chooses

When a story is available to preview, players can open **Story** beside the starting location in a new Solo game. This works in Apocalypse, Outbreak, Rising, Extinction and Custom Sandbox. **Normal play** is selected by default. Players can preview the description, the number of people joining and the settings the story turns off. **Choose** changes the selection for this start. **Cancel** keeps the previous selection. Previewing a story runs no callback and creates no people.

Custom Sandbox settings come later. When the new world starts, Living Fellows checks that the selected story still belongs to an active add-on, matches the preview and fits the final companion limit. It never substitutes a different story. An accepted **Normal play** answer leaves the world without a story and skips the in-world question.

If setup could not offer a choice or the selected story fails its final check, the game can pause to ask in the world. A new question requires at least one available story, no previous Living Fellows save document and a world within its first game hour. A saved answer takes precedence. If the player quits with the question still open, it returns on reload when stories are available.

## What your add-on sees

Living Fellows saves the answer before calling the chosen story's optional `run({ name = ... })`. Use that callback for one-time work. An accepted setup choice runs it before `game.ready`. An in-world choice runs it when the player answers. Loading a saved answer does not repeat it.

Read both results of `lf.scenarios.current()` in `game.ready` and on reload.

| Second result | First result and meaning |
| --- | --- |
| `chosen` | The owner gets its local story name. Other add-ons get the qualified ID. |
| `none` | `nil`. The player kept **Normal play** or chose **On your own** in the world. |
| `waiting` | `nil`. The world still needs an answer. |
| `not_offered` | `nil`. There is no current offer or saved answer to show. |
| `api_unavailable` | `nil`. The handle or story service is unavailable. |

Bring up to four starting companions. The default `how = "appear"` uses a safe square near the player. `"walk_in"` uses a walk-in arrival. The in-world picker explains why a story above the player's companion limit cannot be chosen. Pending people retry for one in-game day, across reloads.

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
