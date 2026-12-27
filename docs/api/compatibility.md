<!-- SPDX-License-Identifier: MIT -->

# Compatibility and saves

See [Timing and recovery](timing.md) for what survives reload.

## API versions

Living Fellows versions and API versions advance independently. An add-on declares the lowest API version it needs in `API.addon`. From the first Workshop release that includes the API, 1.x keeps published names, argument order, payload fields, return shapes and validation rules compatible. New releases can add names, fields and optional arguments. For an unsupported required version, API.addon returns api_version_unsupported and the api field. The console records both the requested and available versions.

Living Fellows supports API 1.0 through 1.4. Declare `api = "1.4"` for conversations, placed Folk, groups, NPC kinds, story starts, Notebook entries, item receipts, watched places, routes, escorts, standoffs or the new relationship and save fields. Declare 1.3 for person lifecycle calls, extended companion reads and events, orders, behaviors or native timed actions. Declare `api = "1.2"` for add-on Search categories, Strange Folk definitions or the `folk.met` and `folk.recruited` events. Declare `api = "1.1"` if the add-on uses `camp.get`, `jobs.define`, `downtime.define`, or the `job.started`, `job.finished`, `activity.started` or `activity.finished` events. Keep `api = "1.0"` when the add-on uses the original API alone. The supported baseline and all sample add-ons are checked together. [API reference](reference.md)

A function deprecated after the Workshop release continues working through 1.x and has a replacement listed in `API.deprecated`. The planned next major version will have a migration guide.

## Inactive and disabled add-ons

In multiplayer, registration can return a handle, but `lf.isActive()` stays false and the add-on never binds. A failed Living Fellows startup also leaves handles inactive.

Callback errors are logged with the add-on ID and callback name. Repeated errors disable that surface until the next load. A failed save restore disables the add-on for the session and keeps its previous data. Check the Living Fellows support report for the add-on's state, task timings, dropped events and retained sections. In API 1.1 it also lists the number of registered job and activity kinds and planning cost in milliseconds per game minute.

## Saving while add-on work is running

Scheduled and ordinary saves leave active add-on jobs and downtime running. On a reload, an unfinished job returns unclaimed and starts again from its first saved step when a companion claims it. An activity that was in progress starts fresh if selected again. Its cooldown begins on completion.

API 1.1 limits a downtime activity's `durationMs` to 1–1,200,000 whole milliseconds (20 minutes). This limit was added before the public API 1.1 tag. [API reference](reference.md)

## Removing and re-enabling an add-on

Each add-on owns one save section under its add-on ID. Save data lives in the game's `LF_AddonsV1` data, alongside Living Fellows' own world data. Remove an add-on and keep playing. Its voice lines, listeners and tasks go away, and its last saved section stays in the save. Re-enable the same add-on with the same ID to restore the section.

With API 1.1, Living Fellows clears open jobs from a missing add-on when the world loads. Previously recorded downtime keeps its display label. Re-enable the same add-on to plan fresh work and recover its last saved data. For example, **Perimeter Walk** keeps the count of completed rounds for each companion and can queue a new round after you re-enable it. [Perimeter Walk example](../../addons/examples/perimeter-walk)

In API 1.2, permanent Folk recruits stay with the party after their add-on is removed. Pre-recruitment encounters retire once they are out of sight and exchange recovery is clear. An active Search makes a recovery return with any cargo already collected if its category has been removed. [Folk removal](strange-folk.md#events-saves-and-removal) · [Search recovery](search-trips.md#reload-and-remove-the-add-on)

In API 1.3, a placed recruit stays with the party when the add-on is removed. An unplaced request fails and an unrecruited stranger leaves once unseen. An order from a removed add-on returns to the companion's default. A named stranger's recruitment guard can be rebound by the original add-on after a restart. [People guide](people.md)

With API 1.4, removal and return follow the state of each feature.

- **Placed Folk.** Unrecruited people retire once unseen. Recruits stay. Recorded stages and endings are saved. A Folk who already died cannot appear again.
- **Groups.** Unrecruited household and camp members depart once unseen. Joined people stay. The world keeps the record of a group that already formed.
- **Escorts and standoffs.** Active records are saved with the strangers. Reload resumes them without their callback closures. When the add-on is absent, the hold ends quietly and the strangers leave once unseen.
- **Story starts.** Missing choices disappear before selection. A saved choice remains afterward. People who already joined stay. Unsettled arrivals can fail after one game day.
- **Notebook entries.** Entries stay in the save and are hidden while their owner is absent. Re-enable the same ID to read them again.
- **Item receipts.** Committed and recovering receipts survive reload and removal. Check the receipt before repeating an exchange.
- **Moves, conversation state and watched places.** These last for the session. Reopen or recreate them when needed and save your own story stage.

Keep an ID stable across updates, or plan for the old ID's data to stay behind. Use a small version field in your own data if you expect its schema to evolve. Capture and restore receive plain values and tables. Each call has bounded depth, size and text length. A capture error keeps the last committed section without affecting the game's save.

## Downgrading Living Fellows

An add-on that requires API 1.1 becomes inactive if you downgrade to an API 1.0 installation. Its save section stays available when you return to a compatible version.

A pre-API Living Fellows release and a game without Living Fellows leave `LF_AddonsV1` alone because Project Zomboid preserves unread global data keys. The add-on is inactive until you re-enable an API-compatible version. This guarantee concerns the add-on's section. Project Zomboid build compatibility and the older mod's own save compatibility still follow their release requirements.
