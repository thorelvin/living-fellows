<!-- SPDX-License-Identifier: MIT -->

# Living Fellows

*You won't die... alone.*

Recruit up to 16 persistent companions in Project Zomboid. Build a camp, give people work and send a squad across town while you keep playing. Your companions carry their own gear, learn skills, get hurt and remember how you treat them. When one dies, they stay dead.

[Field Guide][guide] · [Quick reference][quick] · [Steam Workshop][workshop] · [Changelog](CHANGELOG.md) · [Make an add-on](docs/modding-guide/index.md)

[![Source 0.27.519](https://img.shields.io/badge/release-0.27.519-blue.svg?label=source)][source-tag] [![Project Zomboid 42.23.0](https://img.shields.io/badge/Project%20Zomboid-42.23.0-red.svg)](#install) [![Single-player](https://img.shields.io/badge/mode-single--player-orange.svg)](#install)

![Base Watch shows the camp beside the player's view.](assets/features/base-watch.jpg)

## Install

For **Project Zomboid 42.23.0 Stable**, **single-player** only. Use one edition at a time, and fully quit the game after an update.

| Edition | Setup |
| --- | --- |
| **[Steam Workshop][workshop]** (recommended) | Subscribe to Living Fellows and [ZombieBuddy][zombiebuddy] **2.3.3 or newer**. Complete ZombieBuddy's one-time setup, enable both mods and approve the bridge if asked. [What's in the Workshop version][workshop-notes] |
| **[Windows standalone 0.27.185][standalone]** (older) | Extract the full ZIP, close the game and run **Install.bat**. Then enable Living Fellows. It doesn't need ZombieBuddy. [Release notes][release] |

This page describes the **[0.27.519 source][source-tag]**. The downloads can be older, so some features below may not be in them yet.

**Existing world?** Enable the mods for that save under **Load → More… → Choose Mods**. The [installation guide](INSTALL.md) covers updates from before 0.27.102, other Steam libraries and uninstalling.

**Other NPC mods?** See the tested versions for [Bandits2](docs/compatibility-bandits2.md), [Project A-Life](docs/compatibility-project-alife.md) and [Stay With Me](docs/compatibility-stay-with-me.md).

## Your first evening

1. Press **Home** or click the orange **LF** tab. The **First steps** card in **Status** shows what to do next.
2. Find a survivor, right-click them and choose **Talk**. Get to know them, then choose **Ask about joining**.
3. Right-click the ground and choose **Living Fellows → Establish camp here…**.
4. Right-click a container and choose **Living Fellows → Mark storage as…**. Then give people jobs under **More → Base**.

## What you can do

**Live with people.** Fellows have professions, personalities and trust that changes with how you treat them. Some keep a private diary. They eat, sleep, read, train and talk to each other. Order them to follow, hold an entrance, search a building or go home.

**Run a camp.** Assign cooking, farming, repairs, cleaning, sorting, guarding, trapping, foraging or burial. Farmers look after chickens, cattle and sheep. The Chef cooks meals and preserves harvests. The camp queue explains why a job is waiting and tries again by itself.

**Send expeditions.** One to four companions can scout, scavenge, fish, forage, run a trap line or bring home wood and fuel, on foot or by car. Watch them in a second view while you play. [Plan a trip][expedition]

**Keep the camp awake.** Leave someone indoors on **Base Watch** and the crew keeps working while you travel. Check in by radio.

**Get a ride.** Call a camp driver to pick you up, or Markus Sloane and his yellow taxi. Bring jewelry for the fare.

**Look after the wounded.** Medics use real supplies and native treatments. Carry someone with a broken leg, splint it, then help them walk. [How to help someone walk](#helping-someone-with-a-broken-leg)

**Meet the neighbours.** Traders visit your camp. Households offer work and trade, and warn you off if you walk in uninvited. Bandits scout and raid. Strange Folk have their own voices, habits and stories.

**Carry on after death.** In **The Handover**, start a new survivor at your camp or take over a living recruit, with their skills, gear and wounds.

**Ask EMMA.** An offline county assistant still runs on 1993 computers across the map. Ask about supplies, injuries and jobs, read old files, run a survivor radio or gather everyone for Power Night.

| | |
| --- | --- |
| ![A live expedition beside the player's own view.](assets/features/expeditions.jpg) | ![EMMA's 1993 terminal with a camp report.](assets/features/emma-terminal.jpg) |

## Recently added

- **[Til Death Us Do Part](addons/examples/til-death-us-do-part)**, a playable story. You are Bob Smith. Your wife Kate is upstairs with a broken leg, and someone has tried the door. How will she know it's you coming home?
- **Carry and help walk.** Bring an injured person downstairs, or walk side by side and turn around corners.
- **Resting patients** bandage a bleeding wound and drink the water they carry.
- **Companions open their own tins**, and a missing storage no longer stops them from finding food in the others.
- **Camp jobs try again by themselves** when supplies, space or a worker were missing.

Every version is in the [changelog](CHANGELOG.md).

## Make your own stories

Living Fellows has an API for add-ons in plain Lua. Add people, conversations, households, bandit camps, Strange Folk, letters, trades, camp jobs and whole stories that survive saving and loading.

- **[Modding guide](docs/modding-guide/index.md)**: start here. It includes a complete small story to copy.
- **[Fifteen examples](addons/examples)**, from a voice pack to a full story.
- **[API reference](docs/api/README.md)** and [author tools](docs/api/author-tools.md), including a check you can run without starting the game.

The API is 1.0 in development and may still change before release.

## Helping someone with a broken leg

1. Stand beside them and right-click for **Medical Check** or **Carry**. You both need empty hands to move together.
2. Stop on clear, level ground and choose **Set down**.
3. When a splint supports the leg, choose **Help walk** and wait until you are both ready.
4. Right-click a clear spot within 12 squares on the same floor and choose **Walk here together**. Take corners one straight stretch at a time.
5. For doorways and stairs, choose **Stop helping**, then **Carry**.

If you load a save made during a carry, look at the last clear spot where you carried them. They need room to sit before they can come back.

## Help and development

**Found a bug?** Pause the game and choose **Report a Living Fellows bug**. It drafts a GitHub report with your version and diagnostics for you to read before sending. You can also [open an issue](https://github.com/thorelvin/living-fellows/issues/new/choose).

[Installation](INSTALL.md) · [Contributing and building](CONTRIBUTING.md) · [Architecture](ARCHITECTURE.md) · [MIT license](LICENSE)

Living Fellows is an independent Project Zomboid mod. Project Zomboid belongs to The Indie Stone.

[guide]: https://thorelvin.github.io/living-fellows/
[quick]: https://thorelvin.github.io/living-fellows/quick-reference.html
[workshop]: https://steamcommunity.com/sharedfiles/filedetails/?id=3805760339
[workshop-notes]: https://steamcommunity.com/sharedfiles/filedetails/changelog/3805760339
[zombiebuddy]: https://steamcommunity.com/sharedfiles/filedetails/?id=3619862853
[source-tag]: https://github.com/thorelvin/living-fellows/tree/living_fellows/0.27.519
[standalone]: https://github.com/thorelvin/living-fellows/releases/download/v0.27.185-pz42.23.0/LivingFellows-0.27.185-STANDALONE-WINDOWS.zip
[release]: https://github.com/thorelvin/living-fellows/releases/tag/v0.27.185-pz42.23.0
[expedition]: https://thorelvin.github.io/living-fellows/#ch17_plan
