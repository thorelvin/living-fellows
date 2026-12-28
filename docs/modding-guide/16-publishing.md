# Publish and update

Choose the Project Zomboid build and minimum Living Fellows API version your add-on needs. These are separate from your add-on's version. List all three on the Workshop page. Link to the required Living Fellows distribution and describe its installation requirements.

## Prepare a Workshop item

In the Steam version of Project Zomboid, open **Workshop**, then **Create and update items**. Use the game's template in `Zomboid/Workshop` as the starting folder. Place your add-on folder, including `42/mod.info` and its Lua files, inside the item's `Contents/mods`. Keep `preview.png` and `workshop.txt` beside `Contents`.

Check the preview, dependency and description in the uploader. Publish to limited visibility first and test a subscribed install in a clean save. Disable the local copy for that check. Update the same Workshop item for later releases.

The game loads the dependency named in `require=\LivingFellows`. Workshop item IDs and game mod IDs serve different purposes. List Living Fellows under **Required Items** when its compatible release is on the Workshop.

## Keep updates compatible

Keep your game mod ID, add-on ID and saved story keys stable. Raise your add-on version for fixes or features. Raise the minimum API version when you start using a newer call, field or behavior. State which save upgrades you tested and what happens when someone removes your add-on.

Before uploading an update, reload a copy of an older save with it. Check the lowest game and API versions you advertise. [Compatibility and saves](../api/compatibility.md) explains the API's published guarantees. [Project Zomboid Workshop](https://steamcommunity.com/workshop/about/?appid=108600) is where players subscribe.
