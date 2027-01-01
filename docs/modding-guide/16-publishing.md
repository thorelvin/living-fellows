# Publish and update

You choose two IDs yourself. Steam gives you the third when you upload for the first time.

## Three IDs, three jobs

| ID | Where it comes from | Example | What uses it |
| --- | --- | --- | --- |
| Mod ID | You write it in `42/mod.info` | `YourNameCompanionLog` | The game, saves and `require` lines in other mods |
| Add-on ID | You write it in `API.addon` | `yourname.companion-log` | Living Fellows, for your add-on's saved data and its name in **More > Support** |
| Workshop ID | Steam creates it at the first upload | `3805760339` | Steam, for the item's page, subscriptions and updates |

The number in the table belongs to Living Fellows. Yours will be different.

## Choose your mod ID

Nobody hands out mod IDs, and you don't need to register one. Start with a name you control and add the name of your mod, without spaces. Search the Workshop for it first: two mods with the same ID can't both be used.

```ini
name=Companion Log
id=YourNameCompanionLog
require=\LivingFellows
```

- `name` is the title players see. You can change it later.
- `id` is the mod ID. Choose it before you share the mod, then leave it alone. A save remembers the mod IDs it was played with, so a new ID looks like a missing mod.
- `require` takes a mod ID with a backslash in front. It never takes a Workshop ID.

The folder name, such as `CompanionLog`, is not the mod ID.

## See the IDs in the game

Open **Mods** from the main menu and select your mod. The details on the right show **Mod ID** and **Workshop ID**. The Workshop ID stays empty for a copy in `Zomboid/mods`, because that copy didn't come from Steam. You can also search the list for either ID.

When a game loads, `Zomboid/console.txt` has a line for each mod ID. Your add-on ID follows when Living Fellows has read your definitions.

```text
loading YourNameCompanionLog
[LivingFellows/api] yourname.companion-log 1.0.0: ...
```

If the first line is missing, the game didn't load your mod. If only the second is missing, look at your Lua file and [When it doesn't work](19-troubleshooting.md).

## Prepare the Workshop folder

Make a folder for your item in `Zomboid/Workshop`, beside the game's `ModTemplate`. Copy your mod into `Contents/mods`.

```text
Zomboid/Workshop/
  CompanionLog/
    workshop.txt
    preview.png
    Contents/
      mods/
        CompanionLog/
          42/
            mod.info
            media/lua/shared/YourNameCompanionLog.lua
```

- `preview.png` must be exactly 256 by 256 pixels and no larger than 1000 KB.
- Put only mod folders directly inside `Contents/mods`. The uploader refuses loose files there.
- Copy `workshop.txt` from `ModTemplate` and change its title, description and tags, or fill them in on the upload screen. For a new item, leave out the `id` line. Don't write `id=0`.

## Upload and get your Workshop ID

You need the Steam version of the game, with Steam running.

1. Open **Workshop** from the main menu, then **Create and update items**.
2. Choose your folder. Check the title, description and preview. Set **Visibility** to **Hidden** for the first upload.
3. The game asks if the item is new. Choose **This is a new workshop item**.
4. Press **Upload to Steam Workshop now!** and wait for the log to finish.

Your Workshop ID is now in these places.

| Where | What you see |
| --- | --- |
| The upload log | `new workshop item successfully created with ID=` and the number |
| `workshop.txt` in your item folder | The game adds the line `id=` and the number |
| The address of the item's page | `steamcommunity.com/sharedfiles/filedetails/?id=` and the number |
| A subscriber's computer | The folder `steamapps/workshop/content/108600/` and the number. `108600` is Project Zomboid itself |
| The game's **Mods** screen | **Workshop ID**, for the subscribed copy |

Keep that `workshop.txt` with your source files. Its `id` line tells the game to update your item instead of making a second one.

If the log says you must agree to the Workshop legal agreement, open the item's page on Steam and accept it. Other people can't see the item before that.

## Finish the item's page

- Add Living Fellows under **Required Items**. It's [item 3805760339](https://steamcommunity.com/sharedfiles/filedetails/?id=3805760339). Steam then asks subscribers to get it too. The `require` line in `mod.info` is still needed, because the game reads only that one.
- List the Project Zomboid build, Living Fellows API version and your own version. Say that Living Fellows has its own installation steps, and link to them.
- Put both IDs at the bottom of the description. Players and other modders look for them there.

```text
Workshop ID: your number
Mod ID: YourNameCompanionLog
```

Subscribe to your own item and test it in a clean save. Move your copy out of `Zomboid/mods` and your item folder out of `Zomboid/Workshop` first, so you know which copy the game loads. When it works, change the visibility to **Public**.

## Update the same item

1. Change the files in your item folder and raise the add-on version. Keep the mod ID, add-on ID and saved story keys as they are.
2. Reload a copy of an older save with the update.
3. Choose the same folder in **Create and update items**. The screen shows your Workshop ID. If it says **A new workshop ID will be created**, stop: the `id` line is missing.
4. Write what changed under **Edit Change Notes**, then upload.

Lost the `id` line? Choose **This is an existing workshop item I want to update** and enter the number from the item's page.

State which save upgrades you tested and what happens when someone removes your add-on. [Compatibility and saves](../api/compatibility.md) explains what the API promises. [Project Zomboid Workshop](https://steamcommunity.com/workshop/about/?appid=108600) is where players subscribe.
