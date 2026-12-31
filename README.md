<!-- SPDX-License-Identifier: MIT -->

# Living Fellows

*You won't die... alone.*

Recruit up to 16 persistent companions in Project Zomboid. Build a camp, give people work and send a squad across town while you keep playing. Your companions carry their own gear, learn skills, get hurt and remember how you treat them.

[Field Guide][guide] · [Quick reference][quick] · [Steam Workshop][workshop] · [Changelog](CHANGELOG.md)

[![Source 0.27.516](https://img.shields.io/badge/release-0.27.516-blue.svg?label=source)][source-tag] [![Project Zomboid 42.23.0](https://img.shields.io/badge/Project%20Zomboid-42.23.0-red.svg)](#install) [![Single-player](https://img.shields.io/badge/mode-single--player-orange.svg)](#install)

## Install

Living Fellows supports **Project Zomboid 42.23.0 Stable** in **single-player**. Choose one edition and fully quit and restart the game after updates so the Java bridge reloads.

| Edition | Setup |
| --- | --- |
| **[Steam Workshop][workshop]** | Subscribe to Living Fellows and [ZombieBuddy][zombiebuddy] **2.3.3 or newer**. Complete ZombieBuddy's one-time loader setup, enable both mods and approve the bridge if prompted. See [Workshop Change Notes][workshop-notes] for the packaged version. |
| **[Windows standalone 0.27.185][standalone]** | Download and extract the full ZIP. Close Project Zomboid, run **Install.bat** from the extracted folder and enable Living Fellows. The installer includes the native bridge. See the [release notes][release]. |

This branch documents the **[0.27.516 source build][source-tag]**. Workshop and standalone downloads follow their own publication schedule.

For an existing world, enable the required mods under **Load → More… → Choose Mods** for that save. Updating from before 0.27.102? Clear the old **SurvivorCompanion** entry if it remains listed and enable **Living Fellows**. The same world keeps its companions, gear and camp data.

See the [installation guide](INSTALL.md) for PZO approval, other Steam libraries, updates and uninstalling. Before combining NPC mods, check the tested versions and load orders for [Bandits2](docs/compatibility-bandits2.md), [Project A-Life](docs/compatibility-project-alife.md) and [Stay With Me](docs/compatibility-stay-with-me.md).

## New in 0.27.250

**The Chef can preserve camp harvests.** Mark a container as **Preservation supplies** and another as **Preserved reserve**. To dry herbs or grain, build a drying rack in camp and right-click it to **Mark as a camp drying rack**. To preserve produce or roe, stock the jarring ingredients and give the Chef a reachable powered oven and the matching recipe.

An on-duty Chef works through batches between meals. Dried herbs go to **Regular food** for cooking. Dried grain and cooked sealed jars go into **Preserved reserve** for you to take. Check the camp job queue for drying, heating and any shortages. You can cancel a batch at any stage; turn its oven off first if it is heating. [0.27.250 changelog](CHANGELOG.md#027250---camp-food-preservation) · [0.27.251 fixes](CHANGELOG.md#027251---preservation-batches-you-can-always-cancel)

The source build also includes 0.27.249's melee changes. Free companions can help a friend under attack, move to a clear angle or shove when a swing would catch an ally. A badly hurt companion can dress a serious bleed when there is a lull. [0.27.249 combat notes](CHANGELOG.md#027249---help-a-friend-in-contact)

## Your first evening

1. Press **Home** or click the orange **LF** tab. The **First steps** card in **Status** tracks your progress.
2. Right-click a survivor and choose **Talk**. Get to know them, offer help and ask them to join.
3. Right-click the ground and choose **Living Fellows → Establish camp here…**. Every expedition needs an established camp.
4. Right-click a container and choose **Living Fellows → Mark storage as…**. Assign camp jobs under **More → Base**. When marking an area, left-click its opposite corner to finish.

## Companions and camp life

Fellows have professions, personalities and trust that changes with how you treat them. Some keep private diaries. They use their own supplies, learn skills and carry individual wounds. Order them to follow, hold an entrance, search a building or return to camp. They can keep useful tools and rations while delivering extra loot to marked storage.

- **Work the camp.** Assign jobs for meals, farming, repairs, cleaning, sorting, guarding or burial. Mark the supplies and work areas each job needs. The camp queue explains blocked work and shows when it will try again.
- **Raise livestock.** Farmers feed, water and care for chickens, cattle and sheep in vanilla animal zones within camp work reach. They collect eggs, milk and wool, and gather manure for composting. Put supplies in **Farming** storage and set up separate feed and water troughs.
- **Trap and forage.** Camp Trappers choose sites, bait traps and bring back food. The survivor who collects the catch gets Trapping XP. Daylight foragers use the same search spots as the player. Herbalist knowledge lets them identify medicinal plants. [Camp Trapper setup][trapper]
- **Look after each other.** Medics use stocked first aid kits and native treatments. Fighters can cover a retreat or hold a doorway or stair landing. Offer food, water and medical help to build trust. Hungry companions open their own tins, with a can opener they carry or borrow from marked storage.

### Helping someone with a broken leg

If a story starts with an injured companion who cannot follow, stand beside them and right-click for **Medical Check** or **Carry**. Both people need empty hands to move together. Stop on clear, level ground and choose **Set down**.

After a splint supports the broken leg, choose **Help walk**. Wait until the two are ready, then right-click a clear spot and choose **Walk here together**. You turn together first if you need to, so you can go around corners one straight stretch at a time. Doorways and stairs are too narrow to walk side by side. Choose **Stop helping**, then **Carry**. Stay on the same floor and pick a spot within 12 squares. When you reach the spot, choose **Stop helping**.

In the garage, treat Eli Rourke's leg with a bandage and splint. Once he trusts you and asks for help, choose **Talk to Eli Rourke** to offer an arm or carry him. **Not now** leaves the choice open. You can also right-click the ground to put him down. **Invite Eli to join** is a separate decision.

If you reload during a carry, check the last clear landing where you brought your companion. If broken glass or another hazard blocks that spot, clear it and step aside. Your companion needs space to sit before they can return.

### Base Watch

![Base Watch shows the camp beside the player's view.](assets/features/base-watch.jpg)

Leave an indoor companion on **Base Watch** to keep the camp loaded while you're away. The crew keeps working as you travel. Check in by radio to hear what's happening back home.

## Expeditions and radio

![A live expedition shown beside the player's own view.](assets/features/expeditions.jpg)

Send one to four companions to scout, scavenge, fish, gather wood or fuel, forage or work a trap line. Assign the crew in **Squad**, then choose the task, leader, travel mode and destination in **Expeditions**. Review the trip before sending it. Fuel trips use a car, and other trips can drive when the destination has suitable road access.

Save named trip presets and watch your expedition in a second view while you play. Returning crews can unload into marked camp storage while you're away. Their report shows what arrived, what was stored and what still needs unloading. Expedition map notes record visited sites. [Plan a trip][expedition] · [Set or check a trap line][trap-trip]

Right-click a held or belt-clipped walkie-talkie and choose **Radio orders…** to contact expeditions, companions sent home, Base Watch or pickup services. Tune companion radios to your channel and use **Clip radio on…** in their inventory.

- **Camp Pickup.** Choose an available camp driver and parked car, then meet them at the suggested roadside stop. Eligible followers can ride when seats are available. Ask to go home or choose a destination on the map. The driver returns the car to camp once everyone gets out.
- **Markus's Taxi.** Call Markus Sloane on a powered walkie-talkie, meet his cab by the road and pick a road destination. Bring jewelry for the fare.

![Markus Sloane waits beside his yellow taxi.](assets/features/markus-taxi.jpg)

Base Watch, expeditions, Send Home and Camp Pickup share the companion view. A pickup can borrow it from Base Watch and restore it when the car returns.

## Other survivors

**Traveling traders.** Hester, Errol and Dovie visit established camps with food, hunting supplies or first aid. Clovis walks the roads with handguns, magazines and ammunition. Companions can announce visitors. Right-click a trader and choose **Trade** to see what they offer.

**Households, bandits and Strange Folk.** Households offer work and trade, and remember how you treat them. Bandits scout and raid for supplies. Strange Folk have their own voices and habits, and random encounters can begin on day two.

**The Handover.** When your survivor dies, continue with a new survivor at your marked camp or take over a living recruit where they are, with their skills, gear and wounds. Separated followers can seek shelter and call for help over working radios. Ordinary respawn is also available.

## Meet EMMA

![EMMA's 1993 terminal showing a camp report and its numbered menu.](assets/features/emma-terminal.jpg)

An offline county assistant still runs on computers scattered across the map. Ask EMMA about supplies, injuries, jobs and expeditions. She remembers notes and follow-up questions. Recover locked computers, read pre-outbreak files or reconnect substations to restore grid power.

- **Survivor radio watch.** Mount a walkie-talkie on a powered camp computer, assign a radio operator and decide which new contacts to invite.
- **Power Night.** Open **Local services → Power Night** on an unlocked EMMA computer. Tune in from 20:00 to 21:00 while the grid is on. Available companions may watch or listen, learn and talk about the program afterward. Copy found recordings to expand the archive.

## Example 1 · Til Death Us Do Part

You play Bob Smith. Your wife Kate Smith heard someone try the door while you were both upstairs. With her leg broken, how will she know it’s you coming home?

[Install the story](addons/examples/til-death-us-do-part) and open **Story** beside the starting location in a new Solo game. You can keep your usual clothes or choose a matching outfit. If the house is occupied, its contents stay untouched and you can choose another start.

## Try a camp job add-on

Perimeter Walk demonstrates camp jobs and downtime templates. It uses Living Fellows API 1.0. [Example files](addons/examples/perimeter-walk)

1. Copy `addons/examples/perimeter-walk` into your Project Zomboid `mods` folder. Enable Living Fellows and the example add-on (`LivingFellowsPerimeterWalk`) for the same single-player save.
2. Establish a camp with a ground-level area at least five squares wide and deep. Put a Generalist on duty under **More → Base**, and leave a reachable chair in camp. Guards who are off watch can also claim a patrol.
3. From 06:00 until 21:00 in game, an available worker can claim **Walk the perimeter**. They visit three points near the camp edge. At the last stop they look around and can give an all-clear. During downtime, a companion can spend eight seconds **Whittling** in a seat. A completed session gives that companion a 15-minute real-time cooldown.
4. Open the example's Lua file to see how `jobs.define` plans the route and `downtime.define` registers the seat activity. A `job.finished` listener counts completed rounds per companion and saves those counts with the world. [Example Lua](addons/examples/perimeter-walk/42/media/lua/shared/LFExamplePerimeterWalk.lua) · [Modder API guide](docs/api/README.md) · [Compatibility and saves](docs/api/compatibility.md)

## Support and development

Pause the game and choose **Report a Living Fellows bug**. Describe what happened, review the draft with its version and diagnostic details, then select **Open GitHub draft** to submit it in your browser. **More → Support** has additional diagnostics. You can also use the [GitHub issue form](https://github.com/thorelvin/living-fellows/issues/new/choose).

[Installation](INSTALL.md) · [Full changelog](CHANGELOG.md) · [Contributing and building](CONTRIBUTING.md) · [Architecture](ARCHITECTURE.md) · [Modder API](docs/api/README.md) · [MIT license](LICENSE)

Living Fellows is an independent Project Zomboid mod. Project Zomboid belongs to The Indie Stone.

[guide]: https://thorelvin.github.io/living-fellows/
[quick]: https://thorelvin.github.io/living-fellows/quick-reference.html
[workshop]: https://steamcommunity.com/sharedfiles/filedetails/?id=3805760339
[workshop-notes]: https://steamcommunity.com/sharedfiles/filedetails/changelog/3805760339
[zombiebuddy]: https://steamcommunity.com/sharedfiles/filedetails/?id=3619862853
[source-tag]: https://github.com/thorelvin/living-fellows/tree/living_fellows/0.27.516
[standalone]: https://github.com/thorelvin/living-fellows/releases/download/v0.27.185-pz42.23.0/LivingFellows-0.27.185-STANDALONE-WINDOWS.zip
[release]: https://github.com/thorelvin/living-fellows/releases/tag/v0.27.185-pz42.23.0
[trapper]: https://thorelvin.github.io/living-fellows/#ch15c
[expedition]: https://thorelvin.github.io/living-fellows/#ch17_plan
[trap-trip]: https://thorelvin.github.io/living-fellows/#ch17_traps
