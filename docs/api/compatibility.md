<!-- SPDX-License-Identifier: MIT -->

# Compatibility and saves

See [saved action records](timing.md#actions-that-take-time) and [other state after reload](timing.md#other-state-after-reload).

## API versions

The newest version is `api = "1.2"`. Declare the lowest version that has what you use: an add-on for 1.0 also runs on older copies of Living Fellows, and one for 1.2 is refused there with `api_version_unsupported`. Future minor releases will remain backward-compatible.

Keep the `api` field in `API.addon`. A missing or malformed value gives `addon_api_invalid`. For an unsupported version, `API.addon` returns `nil, "api_version_unsupported", "api"`. The console records the requested and available versions.

Published names, argument order, payload fields, return shapes and validation rules stay compatible across minor releases. New releases can add names, fields and optional arguments. Deprecated functions keep working until the next major release. Check `API.deprecated` for replacements.

## Inactive and disabled add-ons

In multiplayer, registration can return a handle, but `lf.isActive()` stays false and the add-on never binds. A failed Living Fellows startup also leaves handles inactive.

Callback errors are logged with the add-on ID and callback name. Repeated errors disable that surface until the next load. A failed save restore disables the add-on for the session and keeps its previous data. Check the Living Fellows support report for the add-on's state, task timings, dropped events and retained sections. It also lists the number of registered job and activity kinds and planning cost in milliseconds per game minute.

## Saving while add-on work is running

Scheduled and ordinary saves leave active add-on jobs and downtime running. On a reload, an unfinished job returns unclaimed and starts again from its first saved step when a companion claims it. An activity that was in progress starts fresh if selected again. Its cooldown begins on completion.

Set a downtime activity's `durationMs` to a whole number of milliseconds from 1 to 1,200,000 (20 minutes). See [API limits](limits.md).

## Removing and re-enabling an add-on

Each add-on owns one save section under its add-on ID. Save data lives in the game's `LF_AddonsV1` data, alongside Living Fellows' own world data. Remove an add-on and keep playing. Its voice lines, listeners and tasks go away, and its last saved section stays in the save. Re-enable the same add-on with the same ID to restore the section.

Living Fellows clears open jobs from a missing add-on when the world loads. Previously recorded downtime keeps its display label. Re-enable the same add-on to plan fresh work and recover its last saved data. For example, **Perimeter Walk** keeps the count of completed rounds for each companion and can queue a new round after you re-enable it. [Perimeter Walk example](../../addons/examples/perimeter-walk)

Permanent Folk recruits stay with the party after their add-on is removed. Pre-recruitment encounters retire once they are out of sight and exchange recovery is clear. An active Search makes a recovery return with any cargo already collected if its category has been removed. [Folk removal](strange-folk.md#events-saves-and-removal) · [Search recovery](search-trips.md#reload-and-remove-the-add-on)

A placed recruit stays with the party when the add-on is removed. An unplaced request fails and an unrecruited stranger leaves once unseen. An order from a removed add-on returns to the companion's default. A named stranger's recruitment guard can be rebound by the original add-on after a restart. [People guide](people.md)

- **Placed Folk.** Unrecruited people retire once unseen. Recruits stay. Recorded stages and endings are saved. A Folk who already died cannot appear again.
- **Groups.** Unrecruited household and camp members depart once unseen. Joined people stay. The world keeps the record of a group that already formed.
- **Escorts and standoffs.** Active records are saved with the strangers. Reload resumes them without their callback closures. When the add-on is absent, the hold ends quietly and the strangers leave once unseen.
- **Story starts.** A story removed between Solo setup and world creation cannot start. The player can choose in the world if other stories are available. A saved answer remains even if its owner is absent. People who already joined stay. Unsettled arrivals can fail after one game day.
- **Starting fractures.** The save keeps the chosen leg while the companion is due to arrive. Adding a fracture to a definition leaves earlier choices unchanged. Once the companion joins, the game saves the leg's condition with them. After loading, check their condition and let the player offer help again.
- **[Offers of help](people.md#offer-help-to-an-injured-companion).** The save keeps a patient's injury and resting place. An open question, an active lift or walk and queued notifications end at reload. Disabling the requesting add-on stops its updates and closes its open card. The player can continue helping someone already in their care.
- **Notebook entries.** Entries stay in the save and are hidden while their owner is absent. Re-enable the same ID to read them again.
- **Item receipts.** Committed and recovering receipts survive reload and removal. Check the receipt before repeating an exchange.
- **Moves, conversation state and watched places.** These last for the session. Reopen or recreate them when needed and save your own story stage.

Keep an ID stable across updates, or plan for the old ID's data to stay behind. Use a small version field in your own data if you expect its schema to evolve. Capture and restore receive plain values and tables. Each call has bounded depth, size and text length. A capture error keeps the last committed section without affecting the game's save.

## Downgrading Living Fellows

Keep a copy of the save before you downgrade. An add-on stays inactive without a compatible Living Fellows installation, but Project Zomboid keeps its saved section. Load it again with compatible versions of the game and Living Fellows.
