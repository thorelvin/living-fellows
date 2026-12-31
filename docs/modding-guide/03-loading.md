# When your code runs

When Project Zomboid loads your Lua file, register the add-on, its listeners, save data and definitions. A definition describes something Living Fellows can use later, such as a conversation or a job.

Use a prefix you control for the game's mod ID, the add-on ID, Lua filenames, mod-data keys, item types and zombie marks. A matching path can replace another mod's Lua file. Living Fellows reserves `SC`, `LF_` and `LivingFellows`. Local definition names already belong to your add-on and need no prefix. A dot in a local name is refused.

## Read the answer

When a call that does something is refused, its first return is `nil` or `false`. Read the next value for the reason and, when supplied, the third for the field path, such as `members[1].kit[2]`. A call that only reads can return a bare `nil` when there is nothing to show.

## Check a draft

Call `lf.definitions.validate(kind, draft)` at file load or after registration closes. Use `groups`, `dialogue`, `npcs`, `scenarios`, `folk` or `note`. The last uses the same singular spelling as `lf.definitions.get`. A malformed second item in a member's kit points to `members[1].kit[2]`. Dialogue choices must refer to a node in that conversation.

Validation leaves your draft alone. It never calls your functions, claims a name or adds a row to the definition list. The exported add-on still needs to register the definition. Only that step tests whether the name is free, and binding can still find a missing item or translation. Turn the draft mod off when testing the export under the same add-on ID. A second copy gets `addon_id_taken`.

## Wait for the world

Living Fellows seals registration during `OnInitGlobalModData`, after the Lua folders have loaded. It binds queued definitions in add-on ID order. A queued definition may still be refused, for example if it refers to missing text.

Living Fellows restores saved data before it sends [`game.ready`](../api/reference.md#gameready). Start ordinary world actions in that listener or later. Read `lf.definitions.list()` there to check what bound. A ready conversation can still report a refusal for its Talk topic.

If the player chose a [story start](11-stories.md#offer-a-choice-at-the-start) in Solo setup, read `lf.scenarios.current()` at `game.ready`. An ordinary story may already have run its opening. A story that requires a particular house still reads `waiting`. Use that story's `run` for the opening and wait for `scenario.started` to check who arrived.

## What lasts

- The save keeps your add-on data, Notebook entries, notes, named people, companion memories and story records such as a chosen start or a household. It also keeps some action records, such as spawn requests and exchange receipts.
- Register definitions, event listeners and tasks again when Lua loads. After `game.ready`, recreate watches, reopen conversations and restart any session-only work you still need. Old callback functions and queued events are gone.

See [what each action leaves after reload](../api/timing.md#actions-that-take-time).

## Keep callbacks short

A callback is a function you give the API to run later. An event listener is one kind of callback. A callback passed to a walk can run as soon as you stop the walk, before the stop call returns. An event listener runs on a later update.

Use `lf.tasks.every` for small background checks. Prefer a cue such as a conversation choice over searching on a schedule. Respect the task's time budget and return `"pending"` only when you have bounded work to resume. Avoid checks on every frame.

See [Timing and recovery](../api/timing.md) for the order of returns, callbacks and events.
