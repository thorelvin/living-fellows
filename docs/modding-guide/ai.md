# Living Fellows add-on API {api}: everything an AI needs to write an add-on

This one file is the whole API. Living Fellows is a companion mod for Project Zomboid Build 42 (singleplayer). An add-on is a separate small Lua mod that uses it.

## Rules for the AI

0. **Check that you got all of it.** The last line of this file is `END OF THE AI GUIDE`. If you can't see that line, the file was cut. Say so and ask for the rest before you write any code.
1. **Use only the calls listed under "Every call" below.** If a name isn't there, it doesn't exist. Don't guess a name, an argument or an event from what would be logical.
2. Check every call you write against its line: the arguments, their order and the record they take. Most calls take one table or one or two plain values.
3. Say plainly when an idea needs something the API doesn't have, and suggest the nearest thing it can do. Don't fill the gap with an invented call.
4. Start from the working add-on below and change it. Keep its first lines as they are. Only if you use something marked "since API 1.1" or "since API 1.2", write that number as `api`. `lf.people.setLimp` needs 1.1 and `lf.groups.setStanding` needs 1.2.
5. Write the whole add-on. No placeholder coordinates, no definition left half filled, no "see note".
6. Before you answer, check your code:
   - every `lf.` call is in this file, and every field is in its record
   - everything you use is also made: the person is spawned, the Notebook entry is set before it is finished, the walk is started before you ask how it went
   - every stage of the story can be reached, and something happens in each
   - every bracket and every `end` has its partner

## What an add-on looks like

Put two files in `Zomboid/mods/YourMod`:

- `42/mod.info`, with a mod ID of your own:

```ini
{mod.info}
```

- `42/media/lua/shared/YourNameYourMod.lua`. There is no `init.lua`, and nothing calls a function such as `onFirst` for you. Your code runs when the file loads, and after that only through events, tasks and callbacks you register.

`lf` isn't a global. It is what `API.addon` returns. Text that players see is an ordinary string.

## When to call what

- **While the file loads:** `API.addon`, every call marked FILE LOAD ONLY (later they are refused with `api_sealed`), and your `lf.events.on` listeners, so that you don't miss `game.ready`.
- **From the `game.ready` event on:** everything that touches the world or a person.
- **Anything that takes time answers twice.** The call only says it was accepted. The end comes later as an event: `spawn.finished`, `move.finished`, `escort.finished`, `scene.finished`. A person you spawned isn't there yet on the next line.
- Definitions are made once. Never define a conversation, a menu choice or a story inside a callback.
- A refused call returns `nil` or `false`, then a reason, then sometimes the field that was wrong. Check it, and print the reason.
- `lf.save.data` gives you a table while the file loads. Change it whenever you like: it is saved with the world by itself. Only what you keep in it survives a reload, and only text, numbers, true/false and tables of them. Callbacks are never saved. Read the world again at `game.ready`.
- Text has limits. A spoken line is at most 189 bytes. People refuse to talk over each other, so a loop that says many lines at once loses most of them. Spread them out with `lf.tasks.every` or timers.

## Mistakes an AI often makes here

| Wrong | Right |
| --- | --- |
| `lf.people.spawnPeople`, `lf.companions.getPeople`, `lf.quests.setNotebook`, `lf.groups.placeHouseholds` | `lf.people.spawn`, `lf.companions.get`, `lf.quests.set`, `lf.groups.place`. The extra word was a chapter name |
| Passing your own name for a person, such as `"marla"`, where an ID is asked for | Spawn with `key = "marla"`, then `local id = lf.people.find("marla")` |
| `person:setMood()`, `person:addToParty()`, `person.sanity` | `lf.companions.get(id)` returns a plain table to read, without methods. Change a person with `lf.companions.adjust`. There is no sanity. To bring someone in as a companion, spawn with `recruited = true`, or let the player recruit them |
| `lf.interactions.define` on a radio, a door or a tower | It adds a choice to a **person's** right-click menu. For a place, use `lf.places.watch`. For things in the world, use Project Zomboid's own `Events.OnFillWorldObjectContextMenu` |
| `onComplete`, `onInteract`, `objectives` and other fields that seem natural | Only the fields listed in the record do anything |
| `lf.timers.start("x", { hours = 1, onComplete = f })` | `lf.timers.start("x", 1)`, then listen for `timer.finished` |
| `assert` around a definition with a field missing or wrong | The file stops there and nothing below it runs. Fill in every field that isn't marked optional |
| Made-up map coordinates | Use the player's own position, as the add-on below does, or `lf.places.find` for a building |
| `lf.companions.get` for a stranger | It reads recruited companions only. `lf.people.get` reads your strangers too |
| Comparing a status with a word you guessed | Look up what the call returns. `lf.people.rescueStatus` gives a table with `state`, `canCarry` and more, not a word |
| `"bandage"`, `"food"` as an item | The exact type, such as `"Base.Bandage"` or `"Base.TinnedBeans"` |
| A stump, scar or body paint in `clothes` | `appearance.bodyVisuals`, at spawn. Several can share a body location there. In `clothes` two that do make the arrival fail |
| A note the player never gets | `lf.notes.create` makes a loose item. Put it somewhere: `getPlayer():getInventory():AddItem(item)` |
| Trading with a stranger you spawned | `lf.inventory.exchange` is for companions and your own household members. For a stranger, let a dialogue choice take it: `local item = getPlayer():getInventory():getFirstTypeRecurse("Base.Bandage")`, then `if item then item:getContainer():Remove(item) end` |
| A story that runs through every stage in one go | Move one stage for each thing the player does. Use `elseif`, not a row of `if` |
| Quest goals that complete themselves | You set the text and call `lf.quests.finish` yourself |
| An ending returned from a story start | `lf.scenarios.define` only offers a start. Keep the story's stage in `lf.save.data` |
| `lf.places.describe` to name a place | It **reads** street and building words for a map square |
| `lf.timers.now` and other clocks of your own | `getGameTime():getWorldAgeHours()` gives the hours since the world began. For random numbers, `ZombRand(n)` gives 0 to n-1 |

Keep to the setting: Kentucky, July 1993, no newer things. Don't show players game terms or code names.

## A whole add-on that works

{story}

## How to read the list

- `name(argument:Type, optional?:Type) -> result:Type, ...` A `?` or the word optional means you can leave it out.
- `why` as the last result means a reason as text, and sometimes the field that was wrong.
- Texts are shortened here. The full text, and the voice topics for `lf.voice.extend`, are in the API reference on the website.
- FILE LOAD ONLY means it is refused once the world starts.
- A type with a capital letter, such as `PersonSpawnRequest`, is a record. Its fields are under "Records".
- `Name` is a short local name of your own. `Text` is a string for the player.
