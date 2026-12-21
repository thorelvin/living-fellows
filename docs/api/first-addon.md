<!-- SPDX-License-Identifier: MIT -->

# Your first add-on with only Lua

Copy the [Lua starter folder](../../addons/templates/lua-starter) into the game's local mods directory. Rename the folder and change `name` and `id` in `42/mod.info`. Keep `require=\\LivingFellows`. Give the Lua file a unique name and change the add-on ID in the script to one you control. Enable both mods on a Build 42 single-player save.

The starter prints the name of a companion after they join. Start a save and recruit someone to try it. Check the console for a line starting with your add-on's display name. The starter needs API 1.0. To use the calls below, change its required version to the one listed for the feature.

## Recipes

- **Remember a count.** Use `lf.save.section` with `capture` and `restore` to keep a small table. Increase the count in the event callback that records the completed operation.
- **Add a companion line.** Register `lf.voice.define` at file load and keep the returned topic. Call `lf.voice.say(companionId, topic)` from an in-world event or a bounded background task.
- **Bring a named visitor.** With API 1.3, request `lf.people.spawn` after `game.ready`, then use `spawn.finished` or `spawnStatus` to learn the exact ID. [People guide](people.md)
- **Place an order in a ground menu.** With API 1.3, define the order, behavior and timed action at file load. Let the order return a plain intent. Let the behavior read that intent and offer a qualified timed action. Submit the stock action once from its `start` callback. [Hold the Doorway](../../addons/examples/hold-the-doorway)

Install the kit and run it if you want to check an add-on against the game and the public contract. The kit uses the stock game JAR. It checks registration, refusal diagnostics, text and a save/remove/restore cycle. Test an add-on with native gameplay or custom items in a disposable save as well.

```powershell
.\scripts\Test-Addon.ps1 -AddonRoot D:\Mods\CompanionStarter
```

[API reference](reference.md) · [Compatibility and saves](compatibility.md)
