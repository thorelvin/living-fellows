# Modding Living Fellows

## Play Example 1

In [Til Death Us Do Part](../../addons/examples/til-death-us-do-part) you take the role of Bob Smith. You and your wife Kate Smith are upstairs in a house in north Muldraugh. Kate has broken her leg. You need supplies. How long can you afford to leave her alone?

1. Copy the `til-death-us-do-part` folder into `Zomboid/mods` in your game user folder. Check that `42/mod.info` sits just inside the copied folder.
2. Enable Living Fellows 0.27.510 or later and **Til Death Us Do Part**. Those two mods are enough. Start a new Build 42 Solo game.
3. Open **Story** beside the starting location. Find the two rows for **Til Death Us Do Part**. You keep the character you create. Choose **Keep my clothes** for your own look or **Wear story outfit** to dress like Bob. Leaving **Normal play** selected skips the story.
4. Finish creating your character. For Bob's look, you can enter **Bob Smith** and choose the male **Bald Spot** hairstyle. Living Fellows checks the house in this world. If the house is unavailable, you can choose another available story or play on your own.

Right-click Kate and choose **Check in with Kate** before you leave. When you come back, see what she noticed. If you want to discover the rest yourself, play before reading the walkthrough.

## Choose an example to copy

Living Fellows comes with 15 small add-ons. Each one works as it is, and the comments in the code say what every part does. Find the one closest to your idea, copy its folder and change the ID first. Two add-ons with the same ID can't run together.

| Example | Level | What it shows | What to copy |
| --- | --- | --- | --- |
| [Voice Pack](../../addons/examples/voice-pack) | Easy | New lines for companions. No items, no menus. | The whole file. Change the ID and the lines. |
| [Repair Supplies](../../addons/examples/repair-supplies-search) | Easy | One more thing a search expedition can look for. | The whole file. Change the label and the item types. |
| [Event Logger](../../addons/examples/event-logger) | Easy | Events, a small repeated task and saved numbers. | The list of events and the save section. |
| [Lynn's Repair Shop](../../addons/examples/lynn-repair-shop) | Easy | A Strange Folk person in a garage who trades and can join. | The person, the lines and the trade. |
| [Old Friends](../../addons/examples/old-friends) | Easy | Three people with a fixed home on the map. | One person and the position of the home. |
| [The Last Nurse](../../addons/examples/the-last-nurse) | Easy | One survivor with one question before she joins. | The person and the lines. Rename the helper file and its function. |
| [Steady Hand](../../addons/examples/steady-hand) | Medium | Offering an injured companion a lift or an arm. | Menu choices that come and go. |
| [Perimeter Walk](../../addons/examples/perimeter-walk) | Medium | A camp job, a pastime and a count that is saved. | The plan with its steps, and the save section. |
| [Field Serum](../../addons/examples/field-serum) | Medium | An item that helps at once and can go wrong later. | Taking an item without losing it, and a date kept across saves. |
| [Hired Hand](../../addons/examples/hired-hand) | Medium | Someone who works for you for some days and leaves. | Bringing a person in once, and an agreement across saves. |
| [The Courier](../../addons/examples/the-courier) | Medium | A small story from start to end with a notebook, a swap and a walk. | The saved stages. Read it before the longer stories. |
| [The Turnoff](../../addons/examples/the-turnoff) | Hard | A scene with several lines, a walk together and a choice at the end. | `advance()`, which does one small thing for each stage. |
| [Zombie Pen](../../addons/examples/zombie-pen) | Hard | Zombies that companions leave alone, and one they want first. | Going through many zombies a few at a time. |
| [Hold the Doorway](../../addons/examples/hold-the-doorway) | Hard | A new order with its own behavior and timed action. | All three parts together. None of them works alone. |
| [Til Death Us Do Part](../../addons/examples/til-death-us-do-part) | Hard | A story with its own start, house and people. | One idea at a time. Read The Courier and The Turnoff first. |

For something smaller, start from a recipe: [a stranger to talk to](04-people.md#a-stranger-to-talk-to), or [a camp job that remembers](09-camp-work.md#a-camp-job-that-remembers).

## Write your first add-on

An add-on is a separate Project Zomboid mod that uses Living Fellows. The API is the list of calls, data and events Living Fellows makes available to add-ons. Use it to write a conversation, build a story or give companions a new job.

Start with [Companion Log](02-first-addon.md). It prints a name when someone joins and saves the largest party size it has observed. Next, [walk through Example 1](02-first-addon.md#inside-til-death-us-do-part) with the story file open. You can also go straight to [saving](13-saving.md), [testing](15-testing.md) and [publishing](16-publishing.md).

You need a text editor, a little Lua and Living Fellows with API 1.0 for Build 42 single-player. The [test chapter](15-testing.md) covers the optional offline kit.
