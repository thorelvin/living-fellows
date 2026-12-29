# Test your add-on

Start with the author kit, which checks structure and registration without starting the game. Then use a disposable save to check what the player sees and what people do.

## Run the kit

Open PowerShell in the Living Fellows checkout. The kit needs the installed game, Python 3.10 or later as `python.exe` on your path, and a JDK to compile its test driver. For Build 42.23.0 use JDK 25. If the kit cannot find it, set `SC_TEST_JAVA_HOME` to the JDK folder.

Point `-AddonRoot` at the folder containing `42/mod.info`. This command checks the Lua starter. Use your own folder to check Companion Log.

```powershell
.\scripts\Test-Addon.ps1 -AddonRoot .\addons\templates\lua-starter
```

The kit checks layout, definitions, authored text and loading through install, removal and return. If your game is in a different Steam library, pass its folder with `-GameRoot`. Read the printed reason and field path if a check fails. The kit uses Kahlua, the Lua runtime shipped with Project Zomboid.

The optional **Check exported add-on** step uses the author kit without opening a save. It cannot tell whether a household fits. Keep that answer unknown until you can [check the loaded building](10-groups.md#check-a-house-before-assigning-it). Try the exported files with the editor off, then reload the world and check that the same family is still there.

## Try the bench and debug menu

Install the [LF API Test Bench](../../tests/addons/api-test-bench) with `scripts\Install-ApiTestBench.ps1`. In an isolated save, open **LF API Test Bench** from the ground menu and choose **Run all**. Read the instructions on rows that need input.

With game debug entries visible, open **Living Fellows add-ons** from the ground menu. Try a Folk encounter or group. Look at the Support page and copy its report when something fails. It shows add-on versions, callback errors and slow or disabled parts.

## Test the whole loop

For a [story start](11-stories.md#offer-a-choice-at-the-start), try two fresh Solo games. Keep **Normal play** in one and choose your story in the other. Check the answer at `game.ready` and again on reload. Your opening callback should run once in the second world. If the story requires a house, expect `waiting` at `game.ready` on the first start. Check that the player is in the right room when `run` fires. Try a missing house too. The player should keep the original spawn and be able to choose another story or **On your own**. In Custom Sandbox, select a story with several people and then lower the companion limit below that number. Check that the in-world picker shows why the story is unavailable.

Check a fresh save, a reload during the work and removing and re-enabling the add-on. For a story, try declining, walking away and losing a person. For a trade, check both inventories, including after reload. For Companion Log, follow the [two-save check](02-first-addon.md#check-the-log).

Use the disposable save for footsteps, menus, sound and timing. See [Author tools](../api/author-tools.md) for debug and report details.
