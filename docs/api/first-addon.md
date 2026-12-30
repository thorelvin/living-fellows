<!-- SPDX-License-Identifier: MIT -->

# Your first add-on with only Lua

Copy the [Lua starter folder](../../addons/templates/lua-starter) into the game's local mods directory. Rename the folder and change `name` and `id` in `42/mod.info`. Keep `require=\LivingFellows`. Give the Lua file a unique name and change the add-on ID in the script to one you control. Enable both mods on a Build 42 single-player save.

Declare `api = "1.0"` for the initial release. Future minor releases will remain backward-compatible.

The starter prints the name of each recruit and saves the largest party it has seen in the world. Look for `[Companion Starter]` in `console.txt`. Follow the [Companion Log walkthrough](../modding-guide/02-first-addon.md) to build the same add-on under your own name and check the saved count.

## Recipes

- **Remember a count.** Use `lf.save.data` to keep a small table. Update it when the operation completes. See [how Companion Log saves its peak](../modding-guide/13-saving.md).
- **Add a companion line.** Register `lf.voice.define` at file load and keep the returned topic. Call `lf.voice.say(companionId, topic)` from an in-world event or a bounded background task.
- **Bring a named visitor.** Call `lf.people.spawn` after `game.ready`. Use `spawn.finished` or `lf.people.spawnStatus(request)` for the outcome and the exact ID on success. [People guide](people.md)
- **Offer a lift.** Check `lf.people.rescueStatus(id)` when the player opens a companion’s menu. Let the player choose whether to help. [A Steady Hand](../../addons/examples/steady-hand)
- **Place an order in a ground menu.** Define the order, behavior and timed action at file load. Let the order return a plain intent. Let the behavior read that intent and offer a qualified timed action. Submit the stock action once from its `start` callback. [Hold the Doorway](../../addons/examples/hold-the-doorway)

Run the kit from the Living Fellows checkout. It uses the installed game's JAR to check registration, text and a save, remove and restore cycle. Test native gameplay and custom items in a disposable save as well.

```powershell
.\scripts\Test-Addon.ps1 -AddonRoot D:\Mods\CompanionStarter
```

[API reference](reference.md) · [Compatibility and saves](compatibility.md)
