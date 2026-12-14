<!-- SPDX-License-Identifier: MIT -->

# Install Living Fellows

Living Fellows **0.27.185** targets **Project Zomboid 42.23 Stable** in single-player. The Windows standalone edition includes its own native bridge. The bridge also supports the exact **42.22.2** and **42.23.0-RC1** builds. Use one edition at a time.

[Download the Windows standalone ZIP][standalone] · [0.27.185 release notes][release] · [Field Guide](https://thorelvin.github.io/living-fellows/) · [Quick reference](https://thorelvin.github.io/living-fellows/quick-reference.html)

## Steam Workshop

The previous Workshop release was **0.27.125** for **Project Zomboid 42.22.2**. Check which build Steam is serving before installing. [Workshop Change Notes](https://steamcommunity.com/sharedfiles/filedetails/changelog/3805760339) · [0.27.125 release][legacy-release]

1. Close Project Zomboid.
2. Subscribe to [ZombieBuddy](https://steamcommunity.com/sharedfiles/filedetails/?id=3619862853) **2.3.3 or newer** and follow its one-time loader setup. A subscription alone does not install the loader.
3. Subscribe to [Living Fellows](https://steamcommunity.com/sharedfiles/filedetails/?id=3805760339).
4. Start the game and enable both mods. For an existing save, enable both under **More… → Choose Mods** as well.

ZombieBuddy loads Living Fellows' Java bridge. Check its installation preview before approving the mod.

### Updating a save from before 0.27.102

The game records mod IDs in each save. Select the save from **Load**, open
**More… → Choose Mods…**, and enable **Living Fellows** before playing. Clear the
unavailable entry from the earlier release if it is still listed. Workshop
users should also keep **ZombieBuddy** enabled and approve **Living Fellows**
when prompted. The saved companions, inventories and camp data will load
from the same world.

## Standalone Windows

1. Download [Living Fellows 0.27.185 for Windows][standalone].
2. Extract the whole folder. Run the installer from that folder, not from inside a ZIP viewer.
3. Close Project Zomboid and run **Install.bat**.
4. Launch the game normally and enable **Living Fellows** in **Mods** and in the save's **More… → Choose Mods** menu.

No ZombieBuddy installation or Workshop subscription is needed for this edition. If Windows denies access to the game folder, run the installer as Administrator.

The installer checks Steam's registered libraries for the Living Fellows Workshop item, including pending downloads already listed by Steam. If it finds the item, it stops and opens the Workshop page. Unsubscribe there, let Steam finish removing the item, and run **Install.bat** again. Project Zomboid gives Workshop copies priority by default.

If PZO is already installed, Living Fellows keeps PZO's launcher and uses PZO's Java mod loader to start its bridge. Keep third-party Java mods enabled in **F10 → JAVA**. On the next full game launch, allow the Living Fellows bridge if PZO asks. PZO approves each bridge file separately, so an update can require approval again. Skipping the prompt leaves companions unavailable for that launch. PZO and LF retain their own settings, and uninstall removes only LF's entries. Use the complete current download so the installer and bridge match.

For a different Steam library, open a terminal in the extracted folder and run:

```powershell
.\Install.bat -GameRoot "D:\SteamLibrary\steamapps\common\ProjectZomboid"
```

The installer puts the mod in `%USERPROFILE%\Zomboid\mods\LivingFellows` and its managed bridge data in `%LOCALAPPDATA%\LivingFellows`. It adds `LivingFellowsBridge.jar` beside the game executable and updates the launcher configuration. It keeps the original launcher configuration for uninstall and does not modify `projectzomboid.jar`.

For local development, run `Install-Debug.bat` from a source checkout to enable the Debug tab and manual spawn controls.

## Updating or removing the standalone edition

Close the game and run **Install.bat** from the new complete download. The installer updates its managed files together, including the matching native bridge, and enables Living Fellows in the default mod profile.

To remove it, close the game and run **Uninstall.bat** from the extracted release folder. It should end with `UNINSTALL COMPLETE`. Keep `%LOCALAPPDATA%\LivingFellows` intact until uninstall finishes: it contains the ownership records and original launcher configuration. Verified launcher changes from other mods are preserved.

Uninstall also works after Steam's **Verify integrity of game files**, a game update or a PZO install has rewritten the launcher. It removes only what Living Fellows still owns and takes Living Fellows out of the default mod list. Saves keep their own mod lists. It does not remove the Steam Workshop edition: if you are subscribed, the uninstaller names that copy, and you unsubscribe on Steam.

## If something isn't working

- **No companion panel:** press **Home**, look for the **LF** launcher, and check that Living Fellows is enabled for the current save.
- **Runtime inactive or companions appear as shadows:** Workshop users should check ZombieBuddy's loader setup and enable both mods for the save. Standalone users should close the game and rerun the latest installer.
- **Companions missing after a standalone update with PZO:** check **F10 → JAVA**, then fully restart the game and allow the updated Living Fellows bridge if PZO asks. Installing the files does not approve them in PZO. Saved companions wait for their bridge; their records are retained. If the problem continues, include `Zomboid\Lua\pzo_engine.log`, `pzo_engine.prev.log` and `pzo_config.json` in the report.
- **After repairing or reinstalling the game:** rerun the latest `Install.bat`. It can restore the managed bridge entry when the retained installation records still verify. If it refuses, keep those records and report the exact error; do not edit the launcher by hand.
- **"Two copies installed" in game.** A Workshop or upload copy is active alongside a standalone installation. **Review** opens Support with the detected copies and removal instructions. Unsubscribe from the Steam item, move the upload folder out of `Zomboid\Workshop`, or run `Uninstall.bat` to remove the standalone edition. Then restart the game.
- **Two Living Fellows entries:** remove the duplicate installation. The installer warns about an upload staging copy, and the uninstaller names any Workshop subscription or staging copy that keeps loading. A Workshop upload staged under `%USERPROFILE%\Zomboid\Workshop` can also be discovered by the game; keep upload staging outside that directory when using the standalone edition.
- **Very low frame rate or missing models after installing:** close the game, run `Uninstall.bat` and check that it ends with `UNINSTALL COMPLETE` and names no other copy. If the game is still slow after that, Living Fellows is no longer loading. Report it with `%USERPROFILE%\Zomboid\console.txt` from the slow session, your mod list and whether PZO, ZombieBuddy or the Workshop edition is installed.
- **Uninstall refuses:** close the game completely first; saving can take a minute, so check that `ProjectZomboid64.exe` has gone from Task Manager. Then use `Uninstall.bat` from the latest complete download and include the exact error in a report. The uninstaller checks file ownership before changing an unfamiliar installation.

Open **More → Support** for a copyable report. Include it, your game version and the installation error in a [bug report](https://github.com/thorelvin/living-fellows/issues/new/choose).

[standalone]: https://github.com/thorelvin/living-fellows/releases/download/v0.27.185-pz42.23.0/LivingFellows-0.27.185-STANDALONE-WINDOWS.zip
[release]: https://github.com/thorelvin/living-fellows/releases/tag/v0.27.185-pz42.23.0
[legacy-release]: https://github.com/thorelvin/living-fellows/releases/tag/v0.27.125-pz42.22.2
