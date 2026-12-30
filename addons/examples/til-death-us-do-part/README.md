<!-- SPDX-License-Identifier: MIT -->

# Example 1 · Til Death Us Do Part

You play Bob Smith. Your wife Kate Smith broke her leg. Someone just tried the door while you were both upstairs.

## Play

1. Use Living Fellows 0.27.510 or later with its usual single-player setup. Copy this folder, `til-death-us-do-part`, to your Project Zomboid `mods` folder. Enable **Living Fellows** and **Til Death Us Do Part** together.
2. Start a new Solo game. Open **Story** beside the starting location. Choose **Til Death Us Do Part**. You can keep your current clothes or opt in to Bob’s denim shirt, black trousers and black shoes. The shade of denim can vary. The original clothes stay in your inventory.
3. Create your character as usual. For the familiar look, enter **Bob Smith** and choose **Bald Spot** under male hairstyles. The outfit leaves your character’s name and hair alone. The story needs the upstairs bedroom in north Muldraugh. The game checks the house after loading. If it is occupied, unsafe or shows signs of activity, choose another story or **On your own**. Your normal starting location is kept for that choice.
4. Kate sits awake on the mattress with her injured leg stretched out. If the bed is unavailable, she sits beside it. The bedside radio starts off. You can turn it back on whenever you like. Right-click Kate and choose **Check in with Kate**. Ask about her leg or agree on a signal. Look in the Notebook if you lose your place.

A splint can support Kate on level ground. Use **Medical Check** to treat her with real supplies. For stairs, empty both pairs of hands and use **Carry**. Choose **Set down** on clear, flat ground. **Offer to help Kate leave** asks for confirmation. You can cancel. The usual help actions also work.

If you agreed on the signal, leave Kate at home. On your way back, stand just outside the west door and right-click for **Tap twice for Kate**. She has to be close enough to hear you.

A visitor may come to the west door. He wants a clean bandage. Keeping the doors shut, meeting him outside or leaving together can change the outcome. Refusal can lead to a fight. The world continues after the encounter.

## For authors

Read [the story file](42/media/lua/shared/LFHomeStory.lua) alongside the [walkthrough](../../../docs/modding-guide/02-first-addon.md). The add-on uses Living Fellows API 1.0 and ordinary game observations. You can play it without Studio or any other example.

This example is a tribute to Kate and Bob from Project Zomboid. It uses the installed game’s clothing, hair and map, with new dialogue and choices.

The story uses the existing house by 10748, 9417. The Home box covers both floors and some space outside the walls. Crossing that boundary alone cannot confirm an evacuation. The partner's ID, linked movement and a safe landing matter. Trips between observations can be missed. The door and appliance checks observe the world and never create accidents.

The add-on ID is `example.tildeath`. Use a new ID for your own work. The game mod ID is `LFTilDeathUsDoPart`. Removing the story leaves people and belongings in the world. Restoring it to the same save resumes the saved choices.
