# Modding Living Fellows

## Play Example 1

In [Til Death Us Do Part](../../addons/examples/til-death-us-do-part) you take the role of Bob Smith. You and your wife Kate Smith are upstairs in a house in north Muldraugh. Kate has broken her leg. You need supplies. How long can you afford to leave her alone?

1. Copy the `til-death-us-do-part` folder into `Zomboid/mods` in your game user folder. Check that `42/mod.info` sits just inside the copied folder.
2. Enable Living Fellows 0.27.510 or later and **Til Death Us Do Part**. Those two mods are enough. Start a new Build 42 Solo game.
3. Open **Story** beside the starting location. Find the two rows for **Til Death Us Do Part**. You keep the character you create. Choose **Keep my clothes** for your own look or **Wear story outfit** to dress like Bob. Leaving **Normal play** selected skips the story.
4. Finish creating your character. For Bob's look, you can enter **Bob Smith** and choose the male **Bald Spot** hairstyle. Living Fellows checks the house in this world. If the house is unavailable, you can choose another available story or play on your own.

Right-click Kate and choose **Check in with Kate** before you leave. When you come back, see what she noticed. If you want to discover the rest yourself, play before reading the walkthrough.

## Write your first add-on

An add-on is a separate Project Zomboid mod that uses Living Fellows. The API is the list of calls, data and events Living Fellows makes available to add-ons. Use it to write a conversation, build a story or give companions a new job.

Start with [Companion Log](02-first-addon.md). It prints a name when someone joins and saves the largest party size it has observed. Next, [walk through Example 1](02-first-addon.md#inside-til-death-us-do-part) with the story file open. You can also go straight to [saving](13-saving.md), [testing](15-testing.md) and [publishing](16-publishing.md).

You need a text editor, a little Lua and Living Fellows with API 1.0 for Build 42 single-player. The [test chapter](15-testing.md) covers the optional offline kit.
