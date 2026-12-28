# Timing and recovery

## From file load to game.ready

Register your add-on and call its `define` or `voice.extend` methods at file load.
An accepted definition is queued. At world initialization Living Fellows seals
registration and binds definitions in add-on ID order. It then restores world and
add-on data before publishing `game.ready`. Start game actions from that event or
later.

With API 1.4, check definitions from file load onward, including when the handle
is inactive. In `game.ready`, the example sends refused or disabled rows and
partial dialogue diagnostics to your own `report` function. Call
`checkDefinitions(lf, report)` while registering the add-on. If you already
subscribe to `game.ready`, use the loop in that listener.

```lua
local function checkDefinitions(lf, report)
    return lf.events.on("game.ready", function()
        for _, row in ipairs(lf.definitions.list()) do
            if row.state ~= "ready" or row.reason then report(row) end
        end
    end)
end
```

For one local name, call `lf.definitions.get(kind, name)`. Use the built-in
topic as the name of a voice extension. A conversation can be ready while its
Talk topic was refused. Its row carries that topic's reason and field path.

## Return, callback and event

A successful `moveTo`, `escort`, `standoff` or `places.watch` returns a handle
first. Ongoing checks run about once per second. A clear runs in steps about ten
times per second. For a move, escort, standoff or clear finish, Living Fellows
writes the status, queues the event and runs the supplied callback. The callback
can already read the ending. Event listeners run later.

A scene plays its first beat on a later update. When it ends, the status is
readable before `scene.finished` is queued and the callback runs. A successful
`stopScene` runs the callback before it returns.

A successful `stopMove`, `stopEscort` or `stopStandoff` runs the finish callback
inside the stop call. Set your own state before stopping. Here `startWalk`
returns the handle and a stop function, or nil and a refusal reason.

```lua
local function startWalk(lf, id, point, story, report)
    local handle, reason = lf.companions.moveTo(id, point, function(result)
        local outcome = lf.companions.moveStatus(result.handle)
        if story.stage == "walking" then
            story.stage = outcome == "arrived" and "met" or "waiting"
        end
        report(outcome, story.stage)
    end)
    if not handle then return nil, reason end
    story.stage = "walking"
    local function stop()
        story.stage = "waiting"
        return lf.companions.stopMove(handle)
    end
    return handle, stop
end
```

When a walk ends by itself:

1. The status can be read.
2. `move.finished` is queued.
3. Your callback runs.
4. On a later update, your `move.finished` listener runs.

When you call `stopMove`:

1. The status can be read and `move.finished` is queued.
2. Your callback runs.
3. `stopMove` returns.
4. On a later update, your `move.finished` listener runs.

All add-ons share one queue of 256 events and deferred calls. A full queue drops
its oldest entry, but never `game.ready`. An event with no eligible listener is
skipped. Use events to notice changes and status reads to recover the current
state.

## What survives a reload

| Rebuilt or lost on reload | Saved with the world |
| --- | --- |
| Definition rows, listeners, watch handles and callback closures | Add-on save data and sections, Notebook entries, scenario choice and progress, and Folk and group story state |
| Moves and their recent endings, clears and their recent endings, open conversations | Pending spawn requests, retained spawn results and named people |
| Scenes and their recent endings | Companion story memories, which ones have been told and the first reading time of each note |
| Escort and standoff callbacks | Active escorts and standoffs and their recent endings |
| Recent protection endings, speech cooldowns and recognition counters | Active protections and outstanding opening holds, retained exchange receipts and pending recovery |
| Building search cache and in-progress or visibility-blocked placement surveys | Prepared place orders, placement receipts and discovery status, and manual group homes |

## Recover after a missed event or reload

Don't let a story wait for one event only. Check the same fact when the player
talks to the person, in a slow `tasks.every` task or in `game.ready`.

| If you may have missed | Read |
| --- | --- |
| `move.finished`, `move.reached` | `companions.moveStatus(handle)` |
| `scene.finished` | `people.sceneStatus(handle)` |
| `escort.finished` | `people.escortStatus(handle)` |
| `standoff.finished` | `people.standoffStatus(handle)` |
| `clear.finished` | `places.clearStatus(handle)` |
| `spawn.finished` | `people.spawnStatus(request)`, or `people.find(key)` for a named person |
| `person.died`, `person.left` | `people.find(key)`, whose second value is `died` or `left` |
| `companion.recruited` | `companions.get(id)`, or `companions.list()` |
| `companion.died`, `companion.left` | `people.find(key)` for a person you brought in, `companions.get(id)` for others, nil once they are gone |
| `inventory.transferred` | `inventory.status(receipt)` |
| `note.read` | `notes.readAt(name)`, the saved world hour of the first observed reading |
| `place.found` | `places.prepareStatus(name)`, whose saved state is `found` |
| `folk.met`, `folk.recruited` | `folk.get(name)` |
| `scenario.started` | `scenarios.current()`, then `people.find(key)` for each person |
| `quest.dropped` | `quests.get(name)`, whose state is `dropped` |
| `relationship.changed`, `order.changed` | `companions.get(id)` |

Escorts and standoffs keep their last 32 endings with the save. After a reload they read
`pending` until their people have loaded, which takes until the player is near. Walks,
scenes and clearings keep their last 32 endings in this session only. After a reload, use
your own saved stage for those.

`dialogue.closed`, `place.entered`, `job.started`, `job.finished`,
`activity.started`, `activity.finished`, `trip.departed` and `trip.returned` can't
be read back. Save progress in the choice's `run`, or in the `onEnter` callback of the
watch, which doesn't go through the queue.

During the session, keep the move handle and read `moveStatus` if its event was
missed. After reload, use `spawnStatus` or `people.find` for a saved arrival and
`escortStatus`, `standoffStatus` or `protectStatus` for a saved active record.
A missing session handle calls for a fresh read of the person and your saved
story stage.

Keep the original person ID, receipt and item lists in your saved story. The
example reads the exchange status and repeats the same request when safe. A
committed receipt returns without moving anything again. A rolled-back receipt
can retry the transfer. If it is pending, check again later. If it is unknown,
use your saved story and current inventory before deciding whether to transfer.

```lua
local function recover(lf, id, moveHandle, exchange)
    local move = moveHandle and lf.companions.moveStatus(moveHandle)
    if not exchange then return move end
    local state = lf.inventory.status(exchange.receipt)
    if state == "committed" or state == "rolled_back" then
        local receipt, reason = lf.inventory.exchange(id, exchange)
        return move, receipt, reason
    end
    return move, nil, state
end
```
