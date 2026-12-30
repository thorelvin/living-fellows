<!-- SPDX-License-Identifier: MIT -->

# Story starts

Define a story start while Lua loads. Give it a short label and describe what awaits the player. By default the player keeps their usual starting location. If your opening needs a particular room, you can [require a house](#require-a-house).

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

## Require a house

Suppose the opening needs an upstairs bedroom in north Muldraugh. Add this field alongside `people` in the definition above.

```lua
site = {
    label = "Upstairs in north Muldraugh",
    building = "10744:9407:10754:9417",
    room = "bedroom",
    at = { x = 10748, y = 9414, z = 1 },
    approach = { x = 10748, y = 9436, z = 0 },
},
```

The preview shows the place name and warns the player that they may travel briefly while the game checks the house. Follow the [writing rules](style.md) for `label`. Keep it within 48 UTF-8 bytes.

Use [`lf.places.find`](places.md) in a test world to get the building ID. Copy it exactly. Use the map's room name in `room` (up to 64 UTF-8 bytes) and a square inside it in `at`. This identifies which bedroom you mean. Living Fellows chooses clear standing positions in that room. Use whole coordinates at ground level or above.

Pick a clear outdoor `approach` at ground level, 8 to 24 squares from the building. If the house still needs to load, the game takes the player to this spot. The preview cannot tell you whether the house will be available.

Living Fellows checks the exact building, room and floor. The room needs connected spaces for the player and each companion, plus one spare. There must be a way out through a door. An upstairs start also needs usable stairs. A missing or partly loaded house, a blocked route, danger, occupants, a reservation or signs of earlier activity can rule it out. The check leaves the contents in place. It never substitutes another house.

The game checks each story's required house at most once, during the session that creates the world. If the check fails, the player returns to their regular start and can choose another available story or **On your own**. If that square is blocked, the game can use a clear square next to it in the same room, provided the way between them is open.

If the player reloads during the trip, Living Fellows tries to take them back to the original start, even without the story add-on. If Living Fellows cannot confirm a safe return, it keeps the return details for a later load. A saved unanswered question can still offer ordinary stories. A reload cannot start a new house check.

## Offer a matching outfit

For a story with a required house, add an optional [outfit](reference.md#scenariooutfit) alongside `site` and `people`. Solo setup shows two choices for the same story. **Keep my clothes** comes first. **Wear story outfit** is the only choice that changes the player's clothes. Both show a text preview of the pair.

```lua
outfit = {
    player = "A white shirt, jeans and trainers.",
    partner = "A denim shirt, trousers and black shoes.",
    clothes = { "Base.Shirt_FormalWhite", "Base.Trousers_Denim", "Base.Shoes_TrainerTINT" },
},
```

Write `player` and `partner` as short descriptions, each up to 120 UTF-8 bytes. They can use translation keys. The list dresses only the player. To match this preview, replace the neighbour's `appearance` in the first example with the following field.

```lua
appearance = {
    clothes = { "Base.Shirt_Denim", "Base.Trousers", "Base.Shoes_Black" },
},
```

Use one to eight distinct, exact `Base` clothing types in `outfit.clothes`. Choose a different slot for each piece. Supported slots are `shirt`, `shortsleeveshirt`, `tshirt`, `tanktop`, `pants`, `pants_skinny`, `shortpants`, `shortsshort`, `shoes`, `socks`, `skirt`, `longskirt`, `dress`, `longdress`, `jacket` and `sweater`. The installed game decides which garments fit together.

Living Fellows tries the change once after the house passes inspection and the answer is saved, before `run`. It reuses matching clothes from the player's main inventory, adds missing pieces and leaves displaced garments in that inventory. It leaves bags and their contents alone. An incompatible change leaves the story playable in the original clothes. The in-world picker never changes clothes. Reloading leaves later choices alone.

## What your add-on sees

Living Fellows saves the answer before calling the chosen story's optional `run({ name = ... })`. Use it for one-time work. Loading a saved answer does not repeat it.

| Choice | Order on a successful start |
| --- | --- |
| Ordinary story chosen in Solo setup | `run`, then `game.ready`, then `scenario.started` |
| Required house | `game.ready` while waiting, then `run` after arrival in the room, then `scenario.started` |
| Ordinary story chosen in the world | `game.ready`, then `run` when the player answers, then `scenario.started` |

Read both results of `lf.scenarios.current()` in `game.ready` and on reload.

| Second result | First result and meaning |
| --- | --- |
| `chosen` | The owner gets its local story name. Other add-ons get the qualified ID. |
| `none` | `nil`. The player kept **Normal play** or chose **On your own** in the world. |
| `waiting` | `nil`. The world still needs an answer or a house check is pending. |
| `not_offered` | `nil`. There is no current offer or saved answer to show. |
| `api_unavailable` | `nil`. The handle or story service is unavailable. |

Bring up to four starting companions. The in-world picker explains why a story above the player's companion limit cannot be chosen. For an ordinary start, the default `how = "appear"` uses a safe square near the player. Use `"walk_in"` for a walk-in arrival.

With `site`, omit `how` or use `"appear"` for everyone. Keep each person's key free in your add-on. If you spawn someone with that key in `game.ready`, the house story cannot start. Once the game accepts the house, it reserves each pending arrival's key. Calling `lf.people.spawn` with that key in `run` fails with `spawn_key_taken`. Other add-ons can use the same key.

The save keeps the accepted room positions for pending companions. If a spot becomes unsafe, the companion waits for it even if the player moves away. For both kinds of start, Living Fellows can retry pending arrivals for one game day, across reloads.

Listen for the owner-only `scenario.started` after all arrivals settle. Read each person's `key` and `outcome` in `event.people`. A successful arrival gives `"spawned"` and an `id`. A failure gives `"failed"` and a `reason`. Use `lf.people.find(key)` when you need an ID again. People who joined stay when you remove the add-on. The saved answer remains.

## Start as family

Set `relationship = "family"` on a person in `lf.scenarios.define` when the player already knows them as family. For example, Kate Smith is married to Bob Smith when *Til Death Us Do Part* begins.

The person starts with 80 trust and 80 bond on arrival. Both can change through play. Loading a save keeps those changes. The preset grants no permanent status and changes no other companion. It works with either arrival method, subject to the usual site and injury rules.

For a different starting relationship, use a table such as `relationship = { trust = 40, bond = 20 }`. Each supplied number must be a whole number from 0 to 50. Ordinary spawns, household members and Strange Folk accept only the table form.

## Start with a broken leg

To give the neighbour in the example a broken right leg, add `fracture = "right"` alongside `key = "neighbour"`. Tell the player what to expect in the description. For example, "Your neighbour broke a leg. Find a splint or carry them to safety."

Use `"left"` or `"right"` for the lower leg. Omit `how` or use `"appear"`. With a fracture, `"walk_in"` fails with `scenario_invalid` at the person's `how` field. An invalid side gives the same reason at `fracture`. Only a starting companion can receive this injury. Leave `fracture` out of `lf.people.spawn` requests.

Keep this person's key free even if the story has no `site`. An existing person with that key in your add-on prevents the story from starting. Once the game accepts the story, the key is reserved while the companion is due to arrive. Trying to use it in `lf.people.spawn` during that time gives `spawn_key_taken`.

Living Fellows applies the fracture once when the companion joins, with an initial fracture time of 30. After a successful arrival, use the person's ID to [read the injury](people.md#read-a-starting-injury). Give the player time to care for the companion before asking either of them to travel.

### Rest awake on a bed

Add `bed = { x = 10746, y = 9412, z = 1 }` beside `fracture = "right"` on Kate's entry in [Example 1](../../addons/examples/til-death-us-do-part/42/media/lua/shared/LFHomeStory.lua). Use whole coordinates for the foot of the mattress on the east side of a south-facing double bed. Reserve space for the companion on the floor immediately east of that tile and space beside the pillow for the player. The bed is optional. It never moves the player or furniture. Living Fellows uses the game’s awake pose and supports the injured leg on the mattress. No extra animation mod is required.

A missing, incomplete, occupied or blocked bed leaves the companion seated on the clear floor beside it. An unsafe house still prevents the story from starting. The floor position is used for care, distance and saving. The companion stays awake and can talk. Choosing **Carry** or **Help walk** starts a transfer from the mattress. The companion stays where the player takes them.

A missing fracture or a malformed bed point fails with `scenario_invalid` at the affected field. The map check waits for the actual room. Omit `bed` for a floor start.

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
