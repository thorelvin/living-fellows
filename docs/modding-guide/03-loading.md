# When your code runs

When Project Zomboid loads your Lua file, register the add-on, its listeners, save data and definitions. A definition describes something Living Fellows can use later, such as a conversation or a job. Keep filenames distinct across mods. A matching path can replace another mod's Lua file. Reserve the prefixes `SC` and `LivingFellowsAPI` for Living Fellows.

## Wait for the world

Living Fellows seals registration during `OnInitGlobalModData`, after the Lua folders have loaded. It binds queued definitions in add-on ID order. A queued definition may still be refused, for example if it refers to missing text.

Living Fellows restores saved data before it sends [`game.ready`](18-reference.md#gameready). Start world actions in that listener or later. With API 1.4, read `lf.definitions.list()` there to check what bound. A ready conversation can still report a refusal for its Talk topic.

## Keep callbacks short

A callback is a function you give the API to run later. An event listener is one kind of callback. A callback passed to a walk can run as soon as you stop the walk, before the stop call returns. An event listener runs on a later update.

Use `lf.tasks.every` for small background checks. Prefer a cue such as a conversation choice over searching on a schedule. Respect the task's time budget and return `"pending"` only when you have bounded work to resume. Avoid checks on every frame.

See [Timing and recovery](../api/timing.md) for the order of returns, callbacks and events.
