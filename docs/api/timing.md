# Timing and recovery

## From file load to game.ready

Register your add-on and call its `define` or `voice.extend` methods at file load.
An accepted definition is queued. At world initialization Living Fellows seals
registration and binds definitions in add-on ID order. It then restores world and
add-on data before publishing `game.ready`. Start ordinary game actions from
that event or later.

The [story start](story-starts.md) in Solo setup is a preview. An ordinary
choice accepted at world start is saved and runs its optional `run` before
`game.ready`. Read `lf.scenarios.current()` in that listener. A story that
needs a particular house stays `waiting` through `game.ready`. Living Fellows
checks the loaded house and moves the player to the accepted room before
saving that choice and calling `run`. A question left for the in-world picker
also waits for an answer. A saved answer wins on reload. Wait for
`scenario.started` to learn how the starting arrivals turned out.

Check definitions from file load onward, including when the handle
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

Set your story stage before stopping an action. Here `startWalk`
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

All add-ons share one queue of 256 events and deferred calls. A full queue drops
its oldest entry, but never `game.ready`. An event with no eligible listener is
skipped. Use events to notice changes and status reads to recover the current
state.

## Actions that take time

A handle identifies one attempt. Keep it while your story is waiting. Living
Fellows writes the result before it queues a finish event or runs your finish
callback. Event listeners run later. A stop call for a move, scene, escort or
standoff can run the callback before it returns.

| Start call | Accepted return | How it reports the end | Read if you missed it | After reload |
| --- | --- | --- | --- | --- |
| `people.spawn` | Request number | `spawn.finished`. No callback. | `people.spawnStatus(request)` or `people.find(key)` for a named person. | Pending requests, retained results and named people. A pending request can fail if the person did not make it into the save. |
| `companions.moveTo` | Handle | `move.finished` and optional callback. | `companions.moveStatus(handle)` | Session only, including recent endings. |
| `people.moveTo` | Handle | `move.finished` and optional callback. | `people.moveStatus(handle)` | The last completed destination stays. Walks, handles and callbacks end at reload. |
| `people.playScene` | Handle | `scene.finished` and optional callback. | `people.sceneStatus(handle)` | Session only, including recent endings. |
| `people.escort` | Handle | `escort.finished` and optional callback. | `people.escortStatus(handle)` | Active escort and retained endings. An active record can read `pending` while the person loads. The callback is gone. |
| `people.standoff` | Handle | `standoff.finished` and optional callback. | `people.standoffStatus(handle)` | Active standoff and retained endings. An active record can read `pending` while the people load. The callback is gone. |
| `places.clear` | Handle | `clear.finished` and optional callback. | `places.clearStatus(handle)` | Session only, including recent endings and the daily count. |
| `places.protect` | Handle | No event or callback. | `places.protectStatus(handle)` | Active protections and room-door holds still waiting to be released. Other endings are session only. |
| `timers.start` | `true` | `timer.finished` once to the owner, with `name` and `hoursLate`. | `timers.get(name)` returns zero if due. `timers.stop(name)` cancels even a due timer before delivery. | The deadline survives removal. Delivery waits for the owner and listener after `game.ready`. |
| `inventory.exchange` | Receipt key on commit. `nil, "pending"` while an interrupted transfer recovers. | `inventory.transferred` on a new commit. No callback or recovery event. | `inventory.status(receipt)` | Retained receipts and outstanding item recovery. |
| `places.prepare` | `true` | Owner-only `place.found` on first sighting. No callback or event for placement or failure. | `places.prepareStatus(name)` returns `pending`, `placed`, `found` or `failed`. A failed order also gives its reason. | The order and its status are saved. Pending orders resume with placement receipts. A found order stays found. |
| `groups.place` | `true` | No finish event or callback. The assignment gives a manual group a home, and its members appear later when the site is ready. | `groups.get(name)` for the assigned `home`, group state and member states. | The home assignment and group history are saved. |

`places.find` answers immediately with a building ID and its description. To
request a stranger in a room, use `people.spawn` with `how = "appear"` and
`at = { place = id, room = "bedroom" }`. The usual `spawn.finished` and
`spawnStatus` apply. Use `groups.place(name, id)` for a group defined with
`spawn = "manual"`.

The [offers of help](people.md#offer-help-to-an-injured-companion) from
`people.carry(id)`, `people.assist(id)`, `people.walkWith(id, target)` and
`people.setDown(id)` return `true` when the player gets a choice. The player
decides separately for each action. Only the requesting add-on can receive
`rescue.changed` for that action. Its listener runs on a later update.
Keep your own story stage. Offers, active help and undelivered reports end
on reload. Check the companion again after loading.

An accepted `folk.leave(name)` request survives reload. Until the person can
leave unseen, `folk.get(name)` still reads `active`. A departure reports
`person.left` with `addon_leave` and the saved state becomes `left`. Check the
state after loading. A death can interrupt the departure.

Companion walks, story walks, scenes and clearings each keep up to 32 endings
per add-on until reload.
Escorts and standoffs keep up to 32 each per add-on, with 320 endings shared
across the world. Use your own saved story stage when a handle no longer resolves.

An undelivered timer keeps its deadline if the queue fills. Once the listener
starts, the timer is consumed. Record progress before more work in the
listener. A missing timer alone cannot distinguish delivery from cancellation.

## Other state after reload

| Saved | Read after `game.ready` |
| --- | --- |
| Strange Folk state and story stage | `folk.get(name)` |
| Group and member history | `groups.get(name)` |
| Notebook entries | `quests.get(name)` |
| Story start choice and saved arrival records | `scenarios.current()` for the choice and `people.find(key)` for a named person |
| Selected story’s last content choices | `content.get(name)` for each effective setting. A missing story leaves player settings in effect. |
| First reading of a note | `notes.readAt(name)` |
| [Time in a player zone](places.md#time-away-from-home) | Call `places.trackZone(name, area)` again, then read `places.zoneStatus(name)`. Wait for `known` before using the hours. |

The save also keeps add-on data, companion memories and which ones have been told.
Building searches and placement surveys start fresh. Saved placement receipts keep
an interrupted order from placing the same thing twice.

Speech cooldowns start fresh after reload. Recreate watches and reopen
conversations as needed. Register listeners again when Lua loads.

## Recover after a missed event or reload

Don't let a story wait for one event only. Check the same fact when the player
talks to the person, in a slow `tasks.every` task or in `game.ready`.

| If you may have missed | Read |
| --- | --- |
| `move.reached` | `companions.moveStatus(handle)` or `people.moveStatus(handle)` on the handle that started the walk |
| `person.died`, `person.left` | `people.find(key)` for a keyed stranger, or `folk.get(name)` for Strange Folk |
| `companion.recruited` | `companions.get(id)`, or `companions.list()` |
| `companion.died`, `companion.left` | `people.find(key)` for a person you brought in, `companions.get(id)` for others, nil once they are gone |
| `note.read` | `notes.readAt(name)`, the saved world hour of the first observed reading |
| `place.found` | `places.prepareStatus(name)`, whose saved state is `found` |
| `folk.met`, `folk.recruited` | `folk.get(name)` |
| `scenario.started` | `scenarios.current()`, then `people.find(key)` for each person |
| `group.appeared`, `group.met`, `group.changed`, `group.gone` | `groups.get(name)`: `state`, `discovered`, `standing` and `hostileCause` |
| `quest.dropped` | `quests.get(name)`, whose state is `dropped` |
| `relationship.changed`, `order.changed`, `health.changed` | `companions.get(id)`, or `people.get(id)` for a stranger |
| `rescue.changed` | `people.rescueStatus(id)` for current assistance. There is no saved result. Check the person's position if a destination matters. |

`dialogue.closed`, `place.entered`, `place.left`, `job.started`, `job.finished`,
`activity.started`, `activity.finished`, `trip.departed` and `trip.returned` can't
be read back. Save progress in the choice's `run`, or in the watch's `onEnter` or `onLeave`
callback. Recreate watches after loading. The first sample is silent.

Keep the original person ID, receipt, storage choice and item lists in your saved story. The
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
