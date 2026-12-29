<!-- SPDX-License-Identifier: MIT -->

# Author tools

Open Living Fellows' Support page to see the loaded add-ons, their version, API requirement and state. Copy the support report for author details, including callback runs, failures, slow calls, the worst time and disabled areas. A callback is slow above 2 ms. A warning appears after the same callback runs slowly three times. Save callbacks and failed callbacks are left out of timing.

The report shows “N of M definitions ready” for each add-on. The total counts every attempt. The report and `console.txt` list refusals with the name, reason and field path when available. Living Fellows omits invalid names and keeps the first 64 immediate refusals per add-on. This limit does not apply to definitions refused at the seal.

If only the Talk topic was refused at the seal, the report counts the conversation as ready. Look in `console.txt` or check the conversation's row in [`lf.definitions.list()`](reference.md#lfdefinitionslist) for the topic's reason and field path. You can still open the conversation with `lf.dialogue.open`.

With the game's debug mode on, a failed Lua call opens the game's debugger and stops the game, including a failure caught by `pcall` or Living Fellows. Use the debug toolstrip or the debugger's toggle key to turn that off. The copied report still counts the failure.

While the game's debug entries are visible, right-click the ground and open **Living Fellows add-ons**. Try a random Folk or group nearby, inspect its status or show its home coordinates. **Remove and start over** can reset a placed encounter. People who have joined, are on trial or are prisoners are protected from that reset. The menu can also offer the story choice again in a debug world. Start a fresh world to test a story that requires a house.

## Run the author kit

Run the kit with the folder that contains your add-on's `42/mod.info`. This command runs the complete [conversations fixture](../../tests/api/fixtures/guide/conversations) from the Living Fellows checkout.

```powershell
.\scripts\Test-Addon.ps1 -AddonRoot .\tests\api\fixtures\guide\conversations
```

The kit loads the add-on against stock Kahlua, checks definitions and translations, and runs an install, remove and return cycle. Read the printed field path for a refusal. Test physical behavior and custom assets in a disposable save.

The [LF API Test Bench](../../tests/addons/api-test-bench) exercises the public calls with its own people. Install it with `scripts/Install-ApiTestBench.ps1`, then use **LF API Test Bench** in the ground menu of an isolated save. The window marks rows that need hands-on input.

[Getting started](README.md) · [API reference](reference.md)
