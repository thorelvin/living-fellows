<!-- SPDX-License-Identifier: MIT -->

# Living Fellows add-on API

The Living Fellows add-on API runs in Project Zomboid Build 42 single-player saves. Use it to add dialogue and encounters, bring people into a story, give companions work and follow their progress. The API also supports placed Folk and groups, story starts, a Notebook, exact-item exchanges and recognition of zombie-bodied NPCs from other mods.

**Example 1.** [Til Death Us Do Part](../../addons/examples/til-death-us-do-part) puts your Solo character in the role of Bob Smith, Kate Smith's husband. You can keep your clothes or choose Bob's outfit. [Play the story](../modding-guide/01-introduction.md#play-example-1), then [walk through the code](../modding-guide/02-first-addon.md#inside-til-death-us-do-part) to see how one add-on handles a required house, treatment and an unexpected visitor.

For a small example of event listeners, try the [Event Logger](../../addons/examples/event-logger). The [Voice Pack](../../addons/examples/voice-pack) adds companion chatter and a topic of its own. [Perimeter Walk](../../addons/examples/perimeter-walk) shows a camp job, Whittling during downtime and a save section that counts completed rounds. The [API reference](reference.md) lists the published names, types, reasons and limits.

[Lynn's Repair Shop](../../addons/examples/lynn-repair-shop) shows a greeting, barter and recruitment. [Repair Supplies Search](../../addons/examples/repair-supplies-search) adds items to the expedition planner. Follow the [first add-on guide](first-addon.md), or look up [people and companion actions](people.md), [offering help to an injured companion](people.md#offer-help-to-an-injured-companion) and [API limits](limits.md).

- [Conversations](conversations.md) and [encounters](encounters.md)
- [Placed Folk](placed-people.md), [groups](groups.md) and [NPCs from other mods](other-npcs.md)
- [Building searches and prepared places](places.md)
- [Story starts](story-starts.md), [the Notebook](quests.md) and [paper notes](notes.md)
- [Author tools](author-tools.md) and [compatibility and saves](compatibility.md)

## Story examples

- [Til Death Us Do Part](../../addons/examples/til-death-us-do-part) gives Kate and Bob Smith new dialogue and a visitor of their own, Otis Pike. Compare [one trip and the total time away](../modding-guide/02-first-addon.md#two-clocks-for-home).
- [The Courier](../../addons/examples/the-courier) follows a stranger through a trade, a walk and a Notebook entry.
- [The Last Nurse](../../addons/examples/the-last-nurse) opens recruitment after a promise.
- [Old Friends](../../addons/examples/old-friends) gives three Folk homes and reasons to join.
- [A Steady Hand](../../addons/examples/steady-hand) lets the player offer a lift or help a companion walk with a splint.

## Set up your mod folder

Use a Build 42 folder with a `42/mod.info` and Lua under `42/media/lua/shared`, `client` or `server`. Add `require=\LivingFellows` to the mod metadata. If you also provide a root `mod.info`, declare the dependency there too. Enable Living Fellows and the add-on for the same save.

Give each Lua file a name unique to your add-on. Living Fellows reserves the prefixes `SC`, `LF_` and `LivingFellows`. Project Zomboid can override one mod's file with another mod's file at the same relative path, even when your Lua never calls it directly.

## Register while Lua loads

Follow [Companion Log](../modding-guide/02-first-addon.md) to register an add-on, listen for recruitment and save the largest party size you have seen. Choose an add-on ID you control. It identifies the add-on's saved data independently of the Workshop title or Project Zomboid mod ID.

At file load, call `API.addon`, then register `voice.extend`, `voice.define`, `tasks.every`, `save.section`, `save.data` and any `define` calls you use. Definitions include jobs, downtime, supplies, Folk, orders, behaviors, timed actions, interactions, target rules, dialogue, groups, NPC kinds and story starts. Living Fellows seals registrations in `OnInitGlobalModData` after the engine loads all three Lua folders. An accepted definition is queued. Use `lf.definitions.list()` or `lf.definitions.get(kind, name)` in `game.ready` to check what bound. The console and copied support report also summarize the results. See [Timing and recovery](timing.md). A definition can return a field path after its reason. A successful `voice.define` returns its qualified topic as the first value, which you can pass to `voice.say`. Start ordinary world actions in `game.ready` or later. An ordinary [story start](story-starts.md) accepted from Solo setup can run before this event. A story requiring a house waits until after it. Read `firstLoad` if you need to initialize a world once. `events.on` and `events.off` can also change subscriptions at runtime.

Event callbacks run on later scheduler slices. Another companion can move, die or leave before a callback runs. Use the stable `sc-` companion ID from the event and treat a missing snapshot as normal. Reading all sixteen companions averaged roughly 4.4 ms in the controlled snapshot test. Read on demand or on a slow interval.

Keep tasks small and check the numeric `remainingMs` argument before doing expensive work. Return `"pending"` to continue bounded work on another tick. Mod-scoped file writes from your callback use your add-on's file storage in Build 42.23.

## Walk through a camp job

Perimeter Walk uses the camp snapshot that Living Fellows provides to its planner. The planner chooses three points in camp work reach and returns one move_to step for each point. At the last stop it requests the `look_around` pose and an all-clear through `say`. Living Fellows chooses an available worker and runs the steps. [Perimeter Walk example](../../addons/examples/perimeter-walk)

The `job.finished` listener increments the count for `event.companion` when `event.kind` is `example.perimeter:perimeter_walk` and `event.outcome` is `completed`. Its save section stores `{ rounds = { [companionId] = count } }`.

## Test before distributing

From the Living Fellows checkout, run the kit against the folder that contains `42/mod.info`. It uses the installed Project Zomboid runtime and Python 3.10 or later, and runs in Windows PowerShell 5.1 or PowerShell 7.

```powershell
.\scripts\Test-Addon.ps1 -AddonRoot C:\Mods\CompanionLog
```

The kit checks that every definition is ready, checks the layout and Lua boundary, runs the registered events and tasks in stock Kahlua, verifies save and removal round trips, and checks authored text with the same rules as Living Fellows. It checks installed item types and outfits used by authored people and validates conversations, Folk, groups, NPC kinds, story starts and Notebook entries. A nonzero exit means the check failed. Review the printed reason and test your add-on in a cloned save for game-specific interactions.

To try the API in your own game, install the LF API Test Bench with `.\scripts\Install-ApiTestBench.ps1`. It is a test add-on with an in-game window. **Run all** exercises the public calls and events on the bench's own companion and stranger and shows pass, fail, skip or waiting with the reason. Its source in `tests\addons\api-test-bench` shows how the checks work. Use it in a throwaway save. See its README for the details. The bench also shows how your own work is ranked: an idle behavior gets a turn only when the companion has no looting, shelving or camp work of their own, and a downtime activity competes with Living Fellows' own, such as bed rest and gear checks, so in a live game either can take minutes to come up.

See [Compatibility and saves](compatibility.md) and [Writing companion dialogue](style.md).
