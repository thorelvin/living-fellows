# When your code runs

When Project Zomboid loads your Lua file, register the add-on, its listeners, save data and definitions. A definition describes something Living Fellows can use later, such as a conversation or a job.

Use a prefix you control for the game's mod ID, the add-on ID, Lua filenames, mod-data keys, item types and zombie marks. A matching path can replace another mod's Lua file. Living Fellows reserves `SC`, `LF_` and `LivingFellows`. Local definition names already belong to your add-on and need no prefix. A dot in a local name is refused.

## Read the answer

When a call that does something is refused, its first return is `nil` or `false`. Read the next value for the reason and, when supplied, the third for the field path, such as `members[1].kit[2]`. A call that only reads can return a bare `nil` when there is nothing to show.

## Wait for the world

Living Fellows seals registration during `OnInitGlobalModData`, after the Lua folders have loaded. It binds queued definitions in add-on ID order. A queued definition may still be refused, for example if it refers to missing text.

Living Fellows restores saved data before it sends [`game.ready`](18-reference.md#gameready). Start world actions in that listener or later. With API 1.4, read `lf.definitions.list()` there to check what bound. A ready conversation can still report a refusal for its Talk topic.

## What lasts

- The save keeps your add-on data, Notebook entries, notes, named people, companion memories and story records such as a chosen start or a household. It also keeps some action records, such as spawn requests and exchange receipts.
- Register definitions, event listeners and tasks again when Lua loads. After `game.ready`, recreate watches, reopen conversations and restart any session-only work you still need. Old callback functions and queued events are gone.

See [what each action leaves after reload](../api/timing.md#actions-that-take-time).

## Keep callbacks short

A callback is a function you give the API to run later. An event listener is one kind of callback. A callback passed to a walk can run as soon as you stop the walk, before the stop call returns. An event listener runs on a later update.

Use `lf.tasks.every` for small background checks. Prefer a cue such as a conversation choice over searching on a schedule. Respect the task's time budget and return `"pending"` only when you have bounded work to resume. Avoid checks on every frame.

See [Timing and recovery](../api/timing.md) for the order of returns, callbacks and events.
