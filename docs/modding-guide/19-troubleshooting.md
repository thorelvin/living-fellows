# When it doesn't work

Start with what you can see. Keep the first reason and field path from any refused call.

## 1. The mod is missing from the list

Compare your folder to [the starter](02-first-addon.md#create-two-files). In Build 42 the starter's `mod.info` is in `42`, beside `media`. Check the game user folder you actually launch with. Check for `id=` and the dependency line. The kit checks that line for `require=\LivingFellows`. A mod visible on the game's list still has to be enabled in the save before its Lua can register.

## 2. Nothing from my add-on is in console.txt

Put a short `print` before `require` and look for it after starting the save. If you see it, the file ran. Then check the reason from `API.addon` and look for the add-on in Living Fellows' Support page. If the first print is missing, check the current log, the enabled mods, the shared Lua folder and earlier syntax errors. A listener that has never been called cannot print its message.

## 3. A call returned nil

Read the next two returns. A write such as `lf.people.spawn` can return a reason and field path. A read such as `lf.people.get` can return just `nil` when there is no current person to show. Check the [reference](18-reference.md) for that call before treating every `nil` as an error.

## 4. The call says api_unavailable before game.ready

Keep registration at file load. Move world calls into `game.ready` or a later cue. The runtime starts the API and restores saved state before sending that event. If it still refuses inside the listener, check whether the add-on and that part of its API are active. The same reason can mean the world or provider is unavailable.

## 5. A name was refused

Read the field path. `addon_id_invalid` points to the ID passed to `API.addon`. `addon_id_taken` means an add-on already claimed it. A local definition name has its own rules and may already exist under your add-on. Check [add-on registration](../api/reference.md#apiaddon) and [Name](../api/reference.md#name). Keep display text in the label.

## 6. A definition or text key was refused

Copy the Support report and look for “N of M definitions ready” under your add-on. Check the report and `console.txt` for the name, reason and field path. Invalid names are left out. The total counts every attempt, but the report keeps only the first 64 immediate refusals per add-on. Log the reason when a call fails.

If a Talk topic is missing, the seal may have refused just the topic. The report still counts the conversation as ready. In `game.ready`, check the conversation's row in `lf.definitions.list()` for the topic's reason and field path. You can still open the conversation with `lf.dialogue.open`.

`text_key_not_found` means Living Fellows could not find English text for the key at the reported field. Check the spelling and the file under `Translate/EN`.

## 7. The call says person_not_found

Pass a person ID where the call asks for one. Resolve your own stranger's key with `lf.people.find` and check the person with `lf.people.get`. The scene code checks ownership as well as presence. Another add-on's stranger can be on screen and still give you this refusal.

## 8. My callback never came

Check whether the start call returned a handle. A refused start has no finish to report. With a handle, read status to tell a pending action from a finished one. An event listener can miss a queued event, and a finish callback from the old session cannot come back on reload. For a place entry, record progress in the watch's own callback. Use the [recovery table](../api/timing.md#recover-after-a-missed-event-or-reload) to choose the read.

## 9. It works in a new save but fails after reload

Look for a changed add-on ID or a changed save field. Check your saved stage and the current person or receipt at `game.ready`. Use the [reload table](../api/timing.md#actions-that-take-time) to decide which actions to recreate from that stage.

## 10. It fails beside another mod

Check for a shared Lua path and for `addon_id_taken`. Then compare `lf.definitions.list()` with each add-on enabled alone and with both enabled. Living Fellows binds definitions in add-on ID order, and some registries share a world limit. Give your files, IDs and zombie marks distinct prefixes. If the add-on is still ready, log the world call's reason and check for shared limits, such as the number of active strangers.
