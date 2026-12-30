<!-- SPDX-License-Identifier: MIT -->

# A Steady Hand

Offer to carry a companion with a broken lower leg or help them walk with a splint. The player decides each time.

Copy the `steady-hand` folder into `Zomboid/mods`. Enable **Living Fellows** and **A Steady Hand** in the same Build 42 single-player save. Use a Living Fellows build with the API 1.0 rescue calls. The example works with an injured recruit already in the party, including a companion who joined at the start of a story. It adds no people, injuries or supplies.

## Offer help

Stand beside the companion on clear, level ground. Empty both people's hands, finish any current actions and right-click the companion. Under **Living Fellows**, choose their name and open **A Steady Hand**. The menu shows the choices available now.

- **Offer a lift** opens a card with their name. Choose **Carry** and wait for the lift to finish before you move. You can carry someone with or without a splint.
- **Offer an arm** needs a working splint. Choose **Help walk** and wait for the pair to settle. Right-click clear ground a few steps straight ahead on the same floor. Choose **Take a few steps here with** their name. Check the destination, then choose **Walk here together**. Allow 1 to 12 tiles between square centres and leave room for both people along the way.
- To finish, stop on clear ground and choose **Rest here** from the companion's menu. If the two people overlap, right-click the ground and choose **Rest here with** their name. Confirm **Set down** or **Stop helping**.

Choose **Not now** to decline. An unanswered card expires after 15 seconds. Accepting help for a recruit with a new fracture puts them on Stay. Stay close while they settle. They'll need help moving until the leg heals, even if the lift cannot start.

## Adapt the example

[Read the Lua](42/media/lua/shared/LFExampleSteadyHand.lua). Three interactions ask `lf.people.rescueStatus(id)` what to offer. A successful request opens a card. Only the player can start the action. The private `rescue.changed` listener uses `ready` and `arrived` to show short thoughts. Every new stretch needs another choice.

The ground menu uses the last companion ID selected in this session and checks again for an active pair. It forgets that ID on release, interruption or a new session. If you load a save while someone still needs help, choose them again.
