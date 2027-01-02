<!-- SPDX-License-Identifier: MIT -->

# Changelog

## 0.27.533 - Families in your story

Bridge protocol 42.22-isocompanion-46. Add-on API 1.2. Add-ons for 1.0 and 1.1 keep working.

- For mod makers: an add-on hears what happens to its own family or bandit camp. `group.appeared`, `group.met`, `group.changed` and `group.gone` each come once, and a load repeats nothing.
- When a family turns hostile, the event and `lf.groups.get` say why: a weapon aimed at them, trespassing, theft, violence or a murder.
- `person.died` now reaches an add-on when somebody in its family, its camp or its Strange Folk dies. Before, it never came.
- People in a family no longer carry every plank for their windows. In a big house that could be over 150 kg each, and it slowly wore them down. They now carry two and keep the rest in the house.
- `alarm = true` gives a family's or camp's house a live burglar alarm. It rings once, when the player comes in without being invited. The people who live there never set it off.
- `health.changed` tells an add-on when a companion, or a person it brought in, gets badly hurt or recovers.
- `lf.groups.setStanding` lets a story make its own family forgive, trust or turn on the player. A murder is forgiven only when the add-on asks for it by name. Bandit camps are not part of this yet.

## 0.27.532 - Where to start

Bridge protocol 42.22-isocompanion-46. Add-on API 1.1.

- For mod makers: the modding guide now opens with an overview of all 15 example add-ons. It says what each one shows, how hard it is and what to copy from it.
- Two new short recipes to copy: a Strange Folk person you can talk to, and a camp job that saves its progress.
- Nothing changes in the game itself.

## 0.27.531 - On your left!

Bridge protocol 42.22-isocompanion-46. Add-on API 1.1.

- A new Strange Folk: Denny Ruckle went out for his morning run in July and never stopped. Look for him on ordinary streets with homes along them. Torn running clothes, headband, and fitter than anybody you know.
- He sees zombies early, sprints away from them and hides: behind a fence, in the bushes, in somebody's living room. When it has been quiet for half a minute he comes out and runs on. If they find him, he is off again.
- Walk up to him and he stops. He can tell you where he last saw zombies, and he means it. He would love a bottle of water, and he has something for you in return.
- After two bottles of water you can ask him to run with you. He decides after a trial, like everybody else. He keeps out of fights when he can. You can change that in his combat orders.
- He never hits back. Hurt him and he runs from you, and for a whole day he won't talk to you. A trial run ends there and then. As a companion he bears as much as others do, but where they would fight you, he leaves.

## 0.27.530 - Following you with their eyes

Bridge protocol 42.22-isocompanion-46. Add-on API 1.1.

- When somebody walks past in front of a person, that person's head sometimes follows them for a moment. Standing or seated, and they notice each other too, not only you. Only the head turns. At most two people look at the same walker.
- It depends on who they are. Cautious people look most and longest, practical ones only briefly, brave ones seldom. Caring people look longer at someone who is hurt. Strangers keep an eye on you, and someone with a heavy heart hardly looks up.
- Work, orders, danger and talks come first. The setting "Natural behavior" covers this too.
- For mod makers: all 15 example add-ons and the longer examples in the modding guide now have comments. They say what each part does, why it is there, what to change for your own mod, and what goes wrong without it. The code is the same.

## 0.27.529 - They noticed you

Bridge protocol 42.22-isocompanion-46. Add-on API 1.1.

- People show how they are. After a run or a fight they breathe hard, and calm down over about a minute. They shiver when they are cold, and put a hand on what really hurts.
- People notice you. Come back after a few minutes and they turn to you, then go back to what they were doing. After hours apart, or in the morning, companions wave or nod. In the evening they may say goodnight on the way to bed.
- It depends on who they are. Cautious people look up quickly and often. Brave ones take their time, look longer, and hide cold and pain. Caring ones wave even up close and greet you sooner. Practical ones give you a short look and a nod. Close friends greet you sooner. Strangers keep an eye on you without greeting, and someone with a heavy heart barely looks up.
- Work, orders and danger always come first. The setting "Small idle movements" is now called "Natural behavior" and covers all of this: Full, Calm or Off.
- A person from an add-on nods when you end a conversation with them.
- New: a warning before you open a save when part of Living Fellows isn't running. It says what to do, and you can still open the save.
- Fix: you couldn't start an add-on's conversation with someone who was chatting with another companion. The chat now gives way.

## 0.27.528 - A quieter station

Bridge protocol 42.22-isocompanion-46. Add-on API 1.1.

- The Last Broadcast: the radio station is empty of zombies when the story starts. Before, only the way out was cleared, and more than a hundred could stand on Marla's own floor. All upper floors within about 60 metres are now cleared once, with the ground floor below the station and the street outside. Zombies further away can still come.
- The Last Broadcast: Marla's walkie-talkie comes with earphones, so zombies don't hear it. Without them it draws zombies from 8 metres away indoors and 19 metres outdoors. Applies when she gives it to you.
- The story button on the starting location screen says "Choose a story" and has its own colour, so it's easier to find.

## 0.27.527 - The Last Broadcast

Bridge protocol 42.22-isocompanion-46. Add-on API 1.1.

- New story: **The Last Broadcast.** Marla, a half-deaf disc jockey in Irvington, hears a voice every night from the Crossroads Mall. It talks about somebody out there, and what they did that day. Start a new Sandbox game with Living Fellows and choose it on the story screen. Other saves are untouched.
- The story is about you. The voice remembers real things from your game, and no two players hear the same messages. Marla writes them down and gets them slightly wrong. You can set her right.
- Content warning: one version of the story can end with Marla's suicide. It is never shown or described, and what you do can prevent it. A second version leaves the subject out completely. You choose before the game starts.
- In this story no other Living Fellows people turn up, and a radio search finds nobody.
- Fix: a companion who followed you down a staircase could stop on the steps and stay there as long as you kept walking. They now look ahead before the first step only.
- Fix: a companion whose place behind you was a step of a staircase could stay on it for good and ignore that you had left.
- Fix: a new companion who was told to stay no longer says they'll stick close.
- For modders: `lf.people.spawn` says which item in `appearance.bodyVisuals` can't be drawn and why, such as a wrong name, a missing clothing file or a `ClothingItem` shared with another item. Two of these used to fail later with `spawn_interrupted`.
- For modders: a saved body visual that can't be drawn any more is left out after a load. The person still comes back.
- For modders: the guide explains body visuals, and that several can share a body location.

## 0.27.526 - A body that stays as it was made

Bridge protocol 42.22-isocompanion-46. Add-on API 1.1. Add-ons made for 1.0 keep working.

- For modders: `lf.people.spawn` takes `modData`, starting values that other mods read from the person, such as `ZD_LegL`. Living Fellows saves those keys, with later changes to them, and puts them back before the person counts as ready.
- For modders: `legWound` gives a person a wound on the lower leg that heals by the game's own rules. Choose `cut`, which lets them walk, or `broken`, which needs a splint first.
- For modders: `limp` gives a person a limp that stays when the wound has healed. `lf.people.setLimp` changes it or takes it off later. Someone with a limp walks slower and never runs.

## 0.27.525 - No more standing like posts

Bridge protocol 42.22-isocompanion-45.

- People no longer stand like posts. Companions, families and strangers shift about, rub their eyes, brush off their clothes or bite their nails while they stand or sit. What they do fits the moment: heat, tiredness and recent danger show. Work, orders, danger and talks always come first.
- Families at home stand with a wall at their back or at a window, and face the room, the view or their work. They stay out of doorways and the middle of the room when there is a better place.
- The person on watch at home picks windows and walls too, and looks out from there.
- Fix: a companion who was yawning or stretching when you walked off could stay behind for several seconds. They now stop at once and follow.
- New setting "Small idle movements": Full, Calm or Off.
- For modders: `lf.people.spawn` now refuses a tint or texture the clothing item doesn't support right away and names the field, such as `appearance.clothes[3].tint`. Until now the arrival failed later with `spawn_interrupted`.

## 0.27.524 - After you

Bridge protocol 42.22-isocompanion-45.

- Companions get past each other in doorways about twice as fast. Two who met in a doorway could stand face to face for 15 to 25 seconds. The one in the doorway now goes first, and the one waiting steps out of their way instead of backing along it.
- Fix: a companion who had waited for someone to step aside forgot their route the moment the way was clear, and stood still while they planned it again.
- Nobody asks someone with a broken leg to step aside any more. They look for another way after about a second. When somebody who was asked does not move, they stop waiting sooner.
- Fix: on a long detour around someone who cannot walk, a companion could forget the blocked doorway and turn back to it.

## 0.27.523 - One aim is one offence

Bridge protocol 42.22-isocompanion-45.

- A household no longer turns on you for one short press of the aim button. Everyone in the room counted the same aim as an offence of their own, so a family of three could attack within a second, also one that welcomes visitors. One aim is now one offence. After "Lower your weapon!" you have five seconds to do so.
- Aiming with empty hands, or with something that is no weapon, threatens nobody. The right mouse button also opens menus.
- A family's own house no longer has a live burglar alarm. This also covers families in existing saves.
- People no longer stand beside an enemy without striking when that enemy is exactly on a tile corner, as after a teleport. They thought a wall on the far side of the room was in the way.

## 0.27.521 - Quicker to find their way, and no more freezes

Bridge protocol 42.22-isocompanion-45.

- Companions work out a longer way much faster. They used to look for it only a few times a second and stood waiting in between. Now the search goes on in every frame, and slows down when your frame rate drops.
- Fix: the game could freeze for a moment, sometimes for seconds, while a companion looked for a way that was long or blocked. This could happen when scavenging, on expeditions, around cars and in raids. Long searches are now spread over many frames.
- Fix: the same freeze when an expedition turned back from danger, and when followers looked for shelter after your death.

## 0.27.520 - Names you can follow

Bridge protocol 42.22-isocompanion-45.

- Fix: companion names could be missing for a whole session. The game clears its screen elements when you enter a world, and names made before that never came back. The effect for outdoor toilet breaks had the same fault.
- A companion's name now has the same colour as their voice lines. With white voice lines, the names are white too.
- Your companions' names stay visible when you look away or a wall is between you, on the same floor and within 20 tiles.
- The name of the companion selected in the panel is no longer gold. It is a little brighter than the others.

## 0.27.519 - No more seeing people through walls

Bridge protocol 42.22-isocompanion-45.

- Fix: strangers, families and bandits showed as dark figures through walls. They now disappear when a wall comes between you, and come back when you could see them. Your own companions stay visible.

## 0.27.518 - A livelier home

Bridge protocol 42.22-isocompanion-45.

- People in a household no longer stand in a row in the middle of the house. They spread out over the rooms they can reach, move on after a while and sit on free chairs to eat, read, talk and rest. Whoever is on watch walks through the house.
- Fix: a household could spend its days at a locked door, trying to board up a window it couldn't reach. Windows nobody can stand at, such as those high in a stairway, are now dropped at once. They board up the others from inside, and meals and sleep come first.
- Fix: once a window had boards, a household could mistake the boards for the window, which caused an error.
- Without a hammer, planks or nails, a household waits five minutes before trying to board up again.
- For add-on authors: `visitors` decides how a household treats the player: `warn` (as before), `welcome`, `ignore` or `attack`.
- The README is new: shorter, up to date and with a section for people who want to make their own stories.

## 0.27.517 - Clearer help for players and authors

Bridge protocol 42.22-isocompanion-45.

- The tip about inviting someone now names the right button: **Ask about joining**.
- If a wood trip can't find a forest, you are told to choose a logging area on the map. Before, you got the text for foraging.
- When someone from an add-on couldn't find a way to walk in to you, the game could freeze for about three seconds. It now keeps looking in the background.
- After you die, **Quit game** in The Handover now shows its question in front. Before, it opened behind the window and you couldn't answer it.
- For add-on authors: the guide has a complete small story to copy, and says what a stranger does when arriving, joining and leaving. The author kit now lists what it could not test, checks the text of written notes, and only reports missing files that your own add-on asks for.

## 0.27.516 - More for add-on authors

Bridge protocol 42.22-isocompanion-45.

- The author guide has three new recipes: lead zombies with a noise, find zombies near a spot and notice when one dies. A new Read more page points to the best places to learn modding for Project Zomboid itself.

## 0.27.515 - Turning together

Bridge protocol 42.22-isocompanion-45.

- When you help someone walk, the two of you can now turn on the spot. Pick any clear spot in a straight line on the same floor, not only the one right in front of you. Go around corners one stretch at a time without setting them down. Carry them through doorways and on stairs.
- The injured person no longer drifts sideways and lets go just after you start walking together.

## 0.27.514 - A calmer exit

Bridge protocol 42.22-isocompanion-45.

- Closing the game no longer sometimes writes a false bridge error to the log. Your save was not affected.

## 0.27.513 - Bags no longer stop a save

Bridge protocol 42.22-isocompanion-45.

- A household member or Strange Folk who is asleep far away can keep a bottle, or another bag, inside a bag. Before, that could stop Living Fellows from saving at all.

## 0.27.512 - Households remember each other

Bridge protocol 42.22-isocompanion-45.

- Relationships between households now come back after loading in worlds with twelve or more households and camps. Before, LF set them aside: scores, contacts and neighborhood news started over, though the old ones stayed in the save.
- If that happened in your world, the old relationships return the first time you load it. Those of households that have since left are gone, and what happened between them in the meantime was never saved.

## 0.27.511 - Resting patients use what they carry

Bridge protocol 42.22-isocompanion-45.

- A companion resting with a broken leg can bandage their own bleeding wound with a bandage they already carry.
- They can also drink safe water they carry. They stay seated for both.
- Without a bandage or water of their own, they wait for you. They never fit their own splint. People who have not joined you still need your help.

## 0.27.510 - The upstairs bedroom

Bridge protocol 42.22-isocompanion-45.

- In Til Death Us Do Part, Kate sits up on the bed with her injured leg supported. If the bed is missing or unsafe, she stays seated beside it.
- Kate can greet you before the morning chatter starts. Bobby Collins is the visitor at the west door. If his demand ends unexpectedly, the journal leaves his whereabouts open.
- Story authors can request a bed for a companion with a fractured leg. The player still chooses when to offer a hand or lift them.

## 0.27.509 - Til Death Us Do Part

Bridge protocol 42.22-isocompanion-44.

- In the first add-on example, you play Bob Smith at the house in north Muldraugh. Care for your injured wife Kate Smith and decide how to handle a stranger at the door.
- Authors can start a story companion at Family with `relationship = "family"`. Kate starts there. Trust and bond can still change as you play.
- A story set in a particular house can offer a matching outfit in Solo setup. You keep your usual clothes unless you opt in. The choice takes effect only if the house is available.

## 0.27.508 - Time inside and outside a story area

Bridge protocol 42.22-isocompanion-44.

- Story authors can measure the current trip, the last completed trip and the total time a player spends inside or outside a circle or box.
- A trip can continue across a save and reload. Time with the world closed does not count.

## 0.27.507 - Household safety and intruder encounters

Bridge protocol 42.22-isocompanion-44.

- Story add-ons can check for fire, see whether a door is locked or barricaded and tell whether the door blocks sight.
- Authors can follow food in a stove or microwave and check whether the appliance has power.
- Hiding from a robber after loading a save can end an unanswered demand. The countdown pauses during danger.

## 0.27.506 - Care while resting

Bridge protocol 42.22-isocompanion-44.

- Injured companions can eat safe food from their own inventory while they rest.
- A newly bandaged companion can no longer receive two identical wraps from the same treatment.
- Status explains when a hazard or obstruction keeps a companion from returning to their resting spot.
- Story authors can check who treated a leg injury, whether the action finished and what the person actually ate.

## 0.27.505 - Carrying someone downstairs

Bridge protocol 42.22-isocompanion-43.

- Keep your grip when you step straight down onto the exact top edge of a staircase. Line up before you descend.
- If the landing becomes unsafe while you carry someone, their injuries and inventory still save. On reload they wait for the last safe spot to clear. This prevents duplicate items and injuries from broken glass.

## 0.27.504 - Help someone with a broken leg

Bridge protocol 42.22-isocompanion-42.

- Carry an injured companion or give them an arm once you have splinted their leg. Choose a short, clear stretch for each assisted walk. Stop on level ground to set them down.
- Eli can accept help after you treat him in the garage. He can stay with his own group.
- Add-ons can offer help. You choose whether to accept and where to go. Try the new A Steady Hand example.
- The destination menu now opens in front of the Living Fellows dashboard.

## 0.27.503 - Begin a story at a particular house

Bridge protocol 42.22-isocompanion-41.

- A story can tell you which house it needs before you choose it. Living Fellows checks the room, space for everyone and a way out.
- If the house is occupied, missing or unsafe, you can see why and choose another story or play on your own. The check leaves the house and its contents alone.

## 0.27.502 - Choose a story when starting a world

Bridge protocol 42.22-isocompanion-41.

- In Solo, choose a story beside your starting location or keep Normal play. You can see who would join you and which camp features the story would turn off before you decide.
- Your choice applies only to the new world you start. If setup cannot offer the stories, you can still choose in the world.

## 0.27.500 - Meals and urgent thirst

Bridge protocol 42.22-isocompanion-41.

- A thirsty companion can finish picking up a meal from camp storage, including a tin and its opener, even when no clean water is nearby.
- If the companion is still looking for food, an urgent drink takes priority. Danger and new orders can still interrupt the pickup.
- Companions can put a borrowed can opener or knife back on the shelf even when they are still thirsty.

## 0.27.499 - Story settings

Bridge protocol 42.22-isocompanion-41.

- The story choice shows which Living Fellows features each story turns off and explains how losing EMMA affects your camp.
- A story can pause new encounters, diary writing and other features. People already in the world stay. Camp jobs and saved computer data carry on when EMMA is off.
- Your Sandbox settings always take priority. If you remove a story, those settings apply again. Bring it back to the same world to resume its saved choices.

## 0.27.498 - Story walks and watched places

Bridge protocol 42.22-isocompanion-41.

- Story authors can send their own strangers and Strange Folk on walks. They pause to talk, can defend themselves and keep their last completed destination after a reload.
- Add-ons can change a Strange Folk character's story stage after they appear, even from a distance. A requested departure waits until the character is out of sight.
- A story can notice the player, companions or its own people entering or leaving a place. Loading a save, losing sight of someone or a death never counts as crossing a boundary.

## 0.27.497 - Story timers and household conversations

Bridge protocol 42.22-isocompanion-41.

- Add-ons can set timers in game hours. A timer that expires while its add-on is off reports how late it is when the add-on returns.
- Household members can offer a story conversation alongside their usual options. Conversations can use names and numbers from the story, and explain why a reply is unavailable.
- Story households can invite the player in for a limited visit, even by letter. Saving inside an uninvited household now pauses its trespass countdown while the world is closed.
- Add-ons can trade with their own nearby household members. Authors can choose the resident, the household stash or both. Trades can move up to 20 items each way and use receipts to prevent double payment.

## 0.27.496 - Check drafts and household sites

Bridge protocol 42.22-isocompanion-41.

- Add-on authors can check a draft without registering it. The API points to the first invalid field and reports the limits for groups and conversations.
- Inspect a selected square on its actual floor or check whether a household or bandit camp fits a building. The check leaves the draft and the world alone. An unloaded building stays unknown.
- An add-on can see why its own group is waiting. When known, the answer includes the first eligible day or the number of usable spots. Looking into a house and running out of room give different explanations.
- Fixed repeated errors when a survivor stopped boarding up a door.

## 0.27.495 - Nothing stays in the pack

Bridge protocol 42.22-isocompanion-41.

- Search, Fishing, Forage and Send Home crews try suitable shelves first, then a marked Sorting Floor. If the floor is full or out of reach, Camp overflow grows beside storage, up to nine squares. Workers leave doors and passages clear. Only rubbish goes to a marked Trash Pile.
- Workers put supplies away when a shelf has room. Empty overflow squares disappear as the pile shrinks. If there is no safe place to unload, the carrier keeps the supplies, returns to other work and tries again later.
- Indoors, followers keep a safe spot nearby, file through doorways and leave room for others to pass. Search crews avoid corners where furniture blocks the way back out.

## 0.27.494 - Jobs try again by themselves

Bridge protocol 42.22-isocompanion-41.

- Camp jobs, gathering and production check every minute while waiting for supplies, storage space, daylight, weather or an available worker. A failed attempt adds a minute to the wait up to ten minutes. Verified progress resets that count.
- The Base tab and camp computer show when work can try again. Camp work Retry actions are gone, including the right-click plan option. You can still cancel camp work.
- When two checks confirm a work target is gone, the job leaves the queue after its worker settles any tools or cargo. Unloaded targets wait. Old blocked jobs resume on a staggered schedule after loading.
- Add-on jobs keep their three-attempt limit. Authors can set a fixed retry interval or leave it out to use the camp schedule.

## 0.27.493 - Add-on API

Bridge protocol 42.22-isocompanion-41.

- The Living Fellows add-on API is 1.0.

## 0.27.492 - Modding guide and API limits

Bridge protocol 42.22-isocompanion-41.

- The [modding guide](docs/modding-guide/index.md) groups common tasks by topic and gives the API version each one needs. Companion Log now starts with the same version as its finished example.
- The [timing table](docs/api/timing.md) explains how to recover ten actions after a missed event or reload. [API limits](docs/api/limits.md) lists the caps and what happens when a request exceeds one.
- The generated reference explains return values, field paths and event audiences and lists the calls and events added in each version.

## 0.27.491 - Find a house, set out a place

Bridge protocol 42.22-isocompanion-41.

- Add-ons can [find a building](docs/api/places.md) by its rooms and distance, then set out notes, items, bodies and blood while the player is out of sight. They can check the saved result after a reload.
- A story can place a household in the chosen building and let a stranger appear in a room. Companions leave the clues alone until the player discovers the place.
- The Courier now leaves Sam's note beside Jack when he arrives.

## 0.27.490 - Notes and letters

Bridge protocol 42.22-isocompanion-41.

- Add-ons can give the player a [note or letter](docs/api/notes.md) in the game's paper window. The text stays with each copy, even when its story add-on is removed.
- A note can travel in a kit or change hands in a trade. Companions leave unread notes in place and keep the ones they carry for the player.
- Authors can choose handwritten or typed paper. The first reading is recorded once per world. The [Items chapter](docs/modding-guide/08-items.md#leave-a-note) shows how to deliver a letter and recover its reading time after a reload.

## 0.27.489 - A guide for mod authors

Bridge protocol 42.22-isocompanion-41.

- The Notebook now has room for 300 entries, up from 120. Entries from add-ons you've removed stay out of sight and still take up room, and there's now plenty of it.

For add-on authors:

- New [Modding Guide](docs/modding-guide/index.md): your first add-on in ten minutes, a chapter for each part of the API with examples that are tested, recipes built on the game's own code, and help when something doesn't work.
- New example, The Turnoff: a woman asks you to walk her to a meeting point. It shows a scene that carries on after an interruption, an escort, the Notebook, a choice and two endings.
- For add-on authors: after a reload, `lf.people.escortStatus` and `lf.people.standoffStatus` say `pending` while the people are still loading, and can tell how the last 32 ended. The stop calls work then too.
- The API reference explains each call in plain text, and the People page shows how to keep a stranger from being recruited and how to tell whether they've arrived.

## 0.27.488 - Tins in the pot, fuller packs

Bridge protocol 42.22-isocompanion-41.

- The Chef opens labelled tins when there is no fresh ingredient that fits the meal. They use the game's own action and a can opener from the marked storage or their own pack, and put a borrowed one back after the meal. An order or danger stops the opening, and the tin stays sealed.
- Companions take closed tins when they look for food, on trips and for themselves. Before, they left every one behind, because a closed tin can't be eaten as it is. Fresh food comes first, tins without a label last, and dented tins stay behind. Tins in someone's pack don't stop them from looking for a meal.
- New choice for Search trips: **Fill packs before returning**. The crew finds what you asked for first, then picks up useful extras until their normal walking load is reached or it's time to head home. It's off by default, and trip presets remember it.

## 0.27.487 - Blocked doorways and short walks

Bridge protocol 42.22-isocompanion-41.

- Someone standing in a doorway no longer makes a camp job wait for minutes. The worker tries again after two seconds, three times, and only then takes the usual longer pause. The worker notices when a person shuts off the only way in, and still takes another way if there is one. It no longer counts as a failed attempt.
- **Move here** gets people walking at once when the spot is within 12 metres and the way is clear. Near danger, when sneaking, and when something is in the way, they plan the route as before. In a crowded camp that planning could take half a minute. With no danger about, Zomboid's own pathfinding now takes over after five seconds. The same goes for an add-on's `moveTo`.
- For add-on authors: `lf.companions.moveTo` starts just as quickly.
- For add-on authors: an order to a whole group ends a scene just as an order to one person does. Before, someone could stay in the scene after a group Follow.
- For add-on authors: someone alone in a scene stays put when the player is more than 16 metres away. Before, LF let go of them and took hold again several times a second.
- For add-on authors: a stranger under escort can be used in scenes, lines, conversations and menu actions only by the add-on that escorts them. Another add-on gets `person_not_found`.
- For add-on authors: a scene is refused with `person_busy` while someone is on the way somewhere, on a `moveTo` route or the player's Move here. Before, a long scene could run the walk out of time, and that ended the scene. A talk on the way now stops the walk's time limit.
- For add-on authors: only the player's own orders end a scene. During it, `lf.companions.moveTo`, `order` and `emote` answer `companion_busy`, and `lf.people.escort`, `standoff` and `leave` answer `person_busy`.
- For add-on authors: a stranger under escort can take part in a scene of the add-on that escorts them. They follow again afterwards, and an arrival waits until the scene is over.
- For add-on authors: a gesture the game refuses is tried again for three seconds, as when the person is busy. Before, a beat with only a gesture counted as played.
- A story memory from an add-on no longer makes a companion remember the same kind of event twice.
- Pausing the game no longer uses up a scene's waits, the two minutes an escorted person waits for a player who is far away, a companion's time to walk somewhere, or the time someone has to come over for a talk.

## 0.27.486 - Fixes from a bug hunt

Bridge protocol 42.22-isocompanion-41.

- Fix: one damaged or unreadable item slot in a marked crate no longer stops companions from finding the supplies behind it, there or in the next storage.
- Fix: someone guarding a door stays on the side you chose after loading a save.
- Fix: a borrowed can opener goes back even when it ended up in a bag. An opener that has been returned or taken from them is no longer reserved.
- When the shelf a can opener came from has been unmarked or moved, they put it in another marked Tools storage with room.

For add-on authors:

- Fix: a walk or a stop started in a move's own callback now waits for the next update, and every handle ends exactly once.
- Fix: a household or bandit camp isn't created when the world's record of add-on groups is full. It used to appear without a record.

## 0.27.485 - Scenes, exact lines and memories for story add-ons

Bridge protocol 42.22-isocompanion-41.

For add-on authors:

- `lf.people.playScene` lets one to four people speak in turn, with emotes, pauses and thoughts above the player. They stop what they're doing, turn towards the speaker and carry on when the scene ends. `lf.people.stopScene` ends a scene and `lf.people.sceneStatus` reads it.
- A scene ends at once when danger comes near, someone becomes unavailable or moves away, or the player leaves, starts a conversation or gives one of them an order. The add-on gets the reason and the last beat played, in its callback and in `scene.finished`, and `from` carries on where it stopped.
- `lf.people.say` makes one person say an exact line, also in danger.
- `lf.companions.remember` gives a companion a memory in the add-on's own words. It shows in the journal, is told the next time the player asks what they remember, and stays when the add-on is removed. Trust, bond and mood don't change.
- Companions start no small talk while a scene runs.

## 0.27.484 - Add-ons can check their own definitions

Bridge protocol 42.22-isocompanion-41.

For add-on authors:

- `lf.definitions.list()` and `lf.definitions.get(kind, name)` say what became of everything an add-on defined: `queued`, `ready`, `refused` or `disabled`, with the reason and the field at fault. Read them in `game.ready`. The console and the Support report use the same list.
- A missing translation in one job, downtime activity or voice topic only refuses that one. The rest of the add-on's jobs, activities and lines keep working.
- `game.ready` always arrives. When very many events are waiting, the oldest of the others is dropped instead.
- The reference says for every call when it answers and how long it lasts. The new page Timing and recovery shows the order of return, callback and event, and what to read when an event may have been missed.

## 0.27.483 - Player feedback: fixes and clear answers

Bridge protocol 42.22-isocompanion-41.

- Fix: "Promise to help" in a household's right-click menu never worked for supplies, medicine and nearby threats. It stopped with an error, and the menu broke once a promise was active.
- Fix: giving someone an order no longer makes them forget when they last used the toilet or showered, or which TV programmes they've learned from. Their smoking and drinking habits now survive loading a save. A habit an older version has already lost doesn't come back.
- Strange Folk, households and radio calls no longer show internal codes. When something doesn't work, a short sentence above you says why: you're too far away, you don't have what they asked for, or it won't work right now. When the person answers out loud, nothing is added. The "Story:" line is gone from their menu.
- Ask a household to let you in and you now get an answer: they will, you have to lower your weapon first, or they don't trust you enough yet.
- When a squad can't leave on an expedition, the page names the reason, such as a car without fuel or a key, no usable car, or someone in quarantine. The note about radios only shows when the squad can leave.
- New setting in Options > Mods: New bandit camps. Keep the world's own setting, or choose none, fewer or more in a game you're already playing. Camps that already exist stay.
- The settings with a drop-down list in Options > Mods now show their explanation when you hold the mouse over them.
- A marked storage that has been moved or removed is pointed out in the camp's storage list, right above the button that clears its mark.

## 0.27.482 - Companions open their own tins

Bridge protocol 42.22-isocompanion-41.

- Companions open their own tins. When someone is hungry and there is no better food, they open one with the game's own action. Tins with a ring pull need no tool. For the others they use a can opener they carry, or borrow one from marked storage and put it back when they have eaten enough.
- A starving companion without a can opener uses a knife at a table or counter, as you would.
- Unlabelled tins come after all other food, and dog food comes last. They leave dented tins and ration cans alone.
- Fix: giving someone an order no longer makes them forget they have borrowed a can opener.

## 0.27.481 - Companions find the food that's there

Bridge protocol 42.22-isocompanion-41.

- Fix: companions could starve beside full shelves. When one marked storage had been moved, destroyed or wasn't loaded, their search for food waited for it and never went on. They now go past it to the storages that are there. Camp jobs still wait for it, so a shelf that isn't loaded never counts as a shortage.
- Fix: from 82% hunger or 75% thirst, companions let go of the food or water they were taking from a shelf, again and again, and starved in front of it. They now finish taking it. Attackers, wounds, a retreat order and danger to you still interrupt.
- Someone who carries food waits at most 20 seconds for something better, then eats what they have. Food they can't eat right now no longer holds up the rest, and a water shelf they can't reach gives way to the next one.
- When someone is starving and finds no food, console.txt says why, at most once every ten minutes for each companion. The same line is in the copied Support report.

## 0.27.480 - Three add-on examples

Bridge protocol 42.22-isocompanion-41. Three playable add-on stories come with the source.

- The Courier follows Jack Wexler's search for his brother through a trade, a walk and three Notebook steps.
- The Last Nurse opens Sarah Miller's recruitment after a promise. Its conversation helper is included for add-on authors.
- Old Friends gives three Folk homes in Muldraugh, Rosewood and West Point, with a delivery and a meeting that open recruitment.
- Fix: since 0.27.448, right-clicking add-on Strange Folk never showed the choice to ask them to join, even when their add-on allowed it.

## 0.27.479 - Add-on API

Bridge protocol 42.22-isocompanion-41.

- Add-ons can give you branching conversations, regulars with places to be, households and bandit camps. They can bring in strangers who ask for an escort or make a demand you can answer, and offer a story start with companions when you begin a new world.
- The Notebook keeps the things add-ons ask you to do, with steps and a map button when there's a place to find. The Support page shows which add-ons are working.
- Authors can define starting skills and relationships, read their Folk and groups, and use exact-item trades with saved receipts. Companions can follow routes, speak at stops, emote or take built-in orders. Add-ons can watch places, describe them, protect a house or request a small clear before a scene.
- The public API also adds saved add-on tables, a first-load flag, player thoughts and bounded wounds, recognition of zombie-bodied NPCs, and priority choices for downtime.
- The [author guide](docs/api/README.md), [reference](docs/api/reference.md), kit and test bench cover the add-on API. The debug menu and copied Support report help authors check definitions and callback health.
- Fix for add-ons: during the short pause after an action, `lf.companions.emote` answered `emote_refused`. It now answers `companion_busy`, so the add-on knows to try again.
- Fix for add-ons: asking for two people on the same square at the same time accepted both, and the second never came. The second request now answers `square_unsafe` at once. People who walk in at the same time start from different squares.

## 0.27.478 - Add-on groundwork: a notebook for add-ons

Bridge protocol 42.22-isocompanion-41.

- When an add-on writes something down for you, Notebook appears under More, just after Journal. It shows what is still to do and what is behind you. A note can include who asked, where to go and a list of steps. Some notes let you look up the spot on the map or let the note go.
- `lf.quests` can set, read, list, finish and remove notebook entries. Entries belong to the world and stay if their add-on is removed. If you let a note go, only the add-on that wrote it gets `quest.dropped`.
- An add-on can keep ten things still to do and its last twenty endings. The notebook holds up to 120 entries. When the book is full, an old ending makes room, starting with endings from add-ons that are gone.

## 0.27.477 - Add-on groundwork: tools for add-on authors

Bridge protocol 42.22-isocompanion-41.

- The Support page lists your Living Fellows add-ons: name, version, the API each one uses, and whether it works, is partly off after errors (and which parts), is off, needs a newer Living Fellows, or isn't installed while its saved data is kept. Without add-ons there is no list.
- For authors, only when the game runs in debug mode (`-debug`): right-click the ground for "Living Fellows add-ons". Every add-on's Strange Folk and groups are there by name. "Spawn near me" brings a random one into a fitting building near you, whatever the day and Living Fellows' own timing. "Show status" gives what `lf.folk.get` or `lf.groups.get` returns. A placed one has "Show home coordinates". "Remove and start over" takes someone away, also in plain sight, so they can appear again; anyone who joined you, is on trial or is your prisoner stays, and so do boards and dropped things. "Offer the story choice again" asks the story question once more. Answers show above you, and in full in console.txt. The game's own setting for hiding debug menu entries hides this one too.
- Copy the support report and it has one new line for each add-on: how many callbacks ran, how many failed, how many took over 2 ms, and the slowest one. A callback that is slow three times is also named in console.txt.
- When an add-on's callback fails, console.txt now names the function, the line and the file it happened in.
- For add-on authors: `lf.downtime.define` takes `priority`: `low`, `normal` (also when left out) or `high`. High comes before television and ordinary reading, but never before what someone needs: resting when tired, washing, bandages or bed.
- Fix: a companion in camp who carried books, magazines or farm supplies, or a medic short of supplies for their kit, went to storage before following Move here, Check room or Interact, and the order could run out of time. Now your order comes first. Someone you told to stay or guard also keeps their post instead of putting such things away. Too heavy a load, a gift and readying a weapon still come first.
- Fix: Move here, Check room and the open and close door orders were refused while a companion was busy with something ordinary, such as putting things away, searching a cupboard, reading or a camp job. They now drop it and go, as with Follow. A resident who has to finish a last step first goes right after. Treatment, driving and firefighting still can't be interrupted this way. `lf.companions.moveTo` works the same.
- Fix: the Support page and the support report said "unavailable" for the bridge's protocol while the bridge worked. They now show its version.

## 0.27.476 - Add-on groundwork: the story window

Bridge protocol 42.22-isocompanion-41.

- A brand-new world with at least one add-on story now asks, in a window of its own, how your story starts. Each story has its name, its description and how many people join you; the last choice is to start on your own. Pick one, then press Begin. You only choose once. Without add-on stories there is no window.
- The world stands still while the window is open, as with the game's own Survival Guide. If that guide is open, the window waits until you close it. Escape (Start on a gamepad) still opens the game's menu, so you can leave, and the window is there when you come back or load the world again.
- A story with more people than your companion limit is greyed out and says why.
- The window works with the mouse and with a gamepad, and fits every screen and font size. A description that doesn't fit is cut short.
- If the answer can't be written to your save, the window closes, the world goes on, and you are asked again the next time you load.
- Fix: in an add-on's conversation window, text wider than its line, as in languages written without spaces, ran out of the window. It now breaks at the edge.

## 0.27.475 - Add-on groundwork: story starts

Bridge protocol 42.22-isocompanion-41.

- For add-on authors: `lf.scenarios.define { name, label, description, people, run }` adds a way to start a new world. A brand-new world (at most one game hour old, never saved with Living Fellows) with at least one story asks the player once: one of the add-ons' stories, or none. The question stays open across reloads until it is answered. The window that asks comes in the next release; until then the question is only kept.
- A story brings up to four people, who join as companions. Each has a `key`, an `identity`, and the same optional details `lf.people.spawn` takes: `appearance`, `health`, `needs`, `kit`, `skills`, `weapon` and `relationship`. With `how = "appear"` (the default) they are with you from the start; with `how = "walk_in"` they come walking from out of sight. When there is no safe spot, Living Fellows keeps trying for one game day, also after a reload; then that person counts as not coming.
- `run(context)` is called once, right when the player picks the story. The event `scenario.started` comes once everyone has arrived or been given up on, with who came and who didn't. It goes only to the add-on whose story it is.
- `lf.scenarios.current()` reads the world's story from `game.ready` on: its name (another add-on gets the full `addon:name`) and `"chosen"`, or `nil` with `"waiting"`, `"none"` or `"not_offered"`. The answer is saved with the world and stays if the add-on is removed.
- A story with more people than your companion limit is listed but can't be picked. While the question is open, or a story's people are still on the way, Living Fellows' own first visitor stays away; after a story without people the visitor comes as usual.
- An add-on can define two stories, and eight are allowed across all add-ons.

## 0.27.474 - One way to fight anyone on a zombie body

Bridge protocol 42.22-isocompanion-41.

- Companions now fight another mod's NPCs (built on zombie bodies, as Bandits, A-Life and add-on NPCs are) at close range the way they fight zombies: they swing early at someone coming at them, wait for someone a little farther off, step back when crowded, shove when someone is on them, and strike the moment a shove puts them on the ground. After a shove that leaves the person standing, they step back to their weapon's reach before shoving again.
- Someone on the ground gets the same choice of weapon or stomp a downed zombie gets, and a companion with empty hands, or a gun in hand at arm's length, stomps too. A walker nearby doesn't stop them finishing a person.
- Who counts as hostile, how far a fight is chased and who a blow must not hit are unchanged. Fights with Living Fellows' own people, who don't use zombie bodies, keep their own way of fighting.
- In fights with zombies, companions no longer swing at one walking off, such as one going for you: they judge the swing from where the zombie will be when it lands, and follow until it would reach.
- A zombie, or another mod's NPC, that keeps walking off just out of a swing's reach is now shoved to a stop and then struck. A shove lands sooner than a swing, so it still reaches.
- Fix: in a fight with a person, a companion's swing could be cut short 0.6 seconds in, because the check that ends a swing at a dead target didn't know whom the swing was for. This affected fights with every kind of person, bandits included.

## 0.27.473 - Add-on groundwork: other mods' NPCs

Bridge protocol 42.22-isocompanion-41.

- For add-on authors: `lf.npcs.define { name, modDataKey, hostileKey }` tells Living Fellows which zombie bodies are another mod's people. A zombie with any value under `modDataKey` in its mod data is a person to Living Fellows, not a zombie: companions don't strike it, keep it out of their swings, and count it among the people they protect, as they already do for Stay With Me, A-Life and Bandits NPCs. Living Fellows only reads the mod data and never writes to the body.
- Such an NPC is hostile to you and your companions while the value under its `hostileKey` is exactly `true`; companions then fight it as they fight a hostile stranger, and stop once the value changes. Any other value, or none, is neutral.
- A neutral NPC that strikes you or a companion is hostile to all of you until none of you has seen it for 30 seconds. A blow from a weapon counts at once; a bite or scratch counts when it leaves a new wound on someone it stands next to.
- `lf.npcs.status(name)` reads `{ neutral, hostile }`: how many NPCs of that kind Living Fellows came across in the last 5 seconds. A name the add-on didn't define, or one that was refused, reads `nil, "npc_not_found"`.
- An add-on can define two kinds of NPC, and eight are allowed across all add-ons. Definitions are bound as the game finishes loading, in add-on id order; one past either limit is refused with `npc_limit_reached`. A body that Stay With Me, A-Life or Bandits already claims stays theirs. Recognition stays on if Living Fellows turns the add-on off after errors (a failed save restore, or repeated callback errors), so companions don't start striking people they had left alone; only `lf.npcs.status` stops answering (`api_unavailable`).
- Only NPCs built on zombie bodies are recognised. NPCs made as extra players (`IsoPlayer`) are not supported: Living Fellows' scans don't see them.
- The game log's add-on summary at load, and the support summary, now say how many NPC kinds each add-on had bound and which were refused, and why.
- As before, companions hold any swing that would also catch you. If you stand within about a metre of someone they are fighting, step back and they will strike.
- Fix: companions fighting someone on a zombie body (another mod's NPC, or a Bandits or A-Life NPC) who stood inside their weapon's shortest reach kept shoving instead of striking. The game turns such a swing into a shove, and a shove staggers a zombie body without pushing it back; live, one companion shoved 27 times in 30 seconds and never struck. They now step back to their weapon's reach first, as they already do with zombies.
- Fix: two companions fighting the same person could stand in each other's swing, both step back, come back and block each other again; live, the first blow took 23 to 26 seconds. One of the two now holds its place for a moment while the other steps aside, then strikes. A companion stepping back to make room now walks the whole step instead of stopping half way, still in its friend's swing.
- Fix: companions swung at a person running off, such as an NPC lunging after you, and the blow landed out of reach; live, eight swings struck nothing in 30 seconds. In fights with people they now judge the swing from where the person will be when it lands, and keep closing until it would reach. Fights with zombies are unchanged.
- Fix: companions kept swinging over someone knocked to the ground and never hit them; live, two companions swung 44 times over a floored NPC in 30 seconds. A standing swing passes over anyone lying down, so they now swing at the floor, as they already do at a downed zombie.

## 0.27.472 - Companions crowding one person land their blows

Bridge protocol 42.22-isocompanion-41.

- Fixed: companions crowding one person, such as a robber, held every swing for a friend standing in it, and nobody struck. In 0.27.471 five companions stood round one robber for a minute without landing a blow. A swing at a person that would also hit a friend now goes the way a swing at a zombie does: a companion shoves a person who is fighting them, or pressed up against them, when the shove misses the friend; otherwise walks round to a side with nobody in the swing; otherwise steps back, straight or to a free side, and comes back a moment later. In live test fights with three companions round one robber, each of the last five runs landed 2 to 17 blows and no companion held a swing longer than 3 s; on 0.27.471, three runs landed one blow each.
- The same rule holds for Living Fellows' own bandits and households, and for add-on camps and robbers: a group's fighters ringing one of your companions no longer freeze either, so they are a bit more dangerous up close.
- Guns are unchanged: anyone with a friend in the line of fire still holds, as in zombie fights. A shove made with a gun in hand counts as a blow and gets the same shove.

## 0.27.471 - Add-on groundwork: standoffs with an add-on's strangers

Bridge protocol 42.22-isocompanion-41.

- For add-on authors: `lf.people.standoff(ids, demand, onFinished)` has one to four of the add-on's own strangers rob you with Living Fellows' own bandit challenge and toll. It returns a handle; `lf.people.stopStandoff(handle)` ends it, and `lf.people.standoffStatus(handle)` reads `pending` or how it ended.
- `demand.take` is `"toll"` (they pick, as Living Fellows' own bandits do) or a list of up to seven items in all as `{ type, count }`. They take what you have of those; if you have none, they tell you you've got nothing worth the trouble and it ends `paid` with no items. `demand.seconds` (10 to 60, default 20) is how long you have to set it down after the 3-second challenge.
- A standoff ends once, at the turning point: `paid` when you set the items down, `refused` when you refuse or time runs out, `fought` when you aim a weapon at them, close in, run or strike one, and `fled` when you get out of their sight first. `standoff.finished` (sent only to the add-on that started it) and the callback carry the handle, the ending, the robbers' ids and the items set down. With no turning point it ends `interrupted` with a reason: `standoff_stopped`, `people_gone`, `player_died`, `no_contact` (nobody challenged you within 60 seconds), or, with no event, `addon_missing` and `addon_disabled`.
- With `demand.after = "leave"` (the default) they pick up what you paid and walk off, walk off after you flee, and walk off after a fight once they have lost you for 30 seconds. With `"stay"` they stay after you pay and leave you alone (coming back for what you set down is still a fight), and after a refusal, a fight or a flight they attack on sight until their stay ends.
- Your companions hold fire through the challenge and the demand and join in once it becomes a fight, as with Living Fellows' own camps. Robbers don't surrender; one who is badly hurt breaks off and walks away. Like Living Fellows' own bandits, robbers put the standoff before eating or drinking while it is under way or while they are fighting you, but not while they only wait out a stay. Walkers near them still come first.
- While a standoff holds them, its robbers can't be talked to, escorted, recruited or given an add-on's menu actions, and `lf.people.leave` refuses them until it has ended. Starting one closes an open add-on conversation with them. One standoff runs at a time, and at least one robber must be within 30 meters of you.
- Up to four add-on strangers can be around at once, all add-ons together (it was two). They still count toward the companion limit.

## 0.27.470 - Add-on groundwork: bandit camps from add-ons

Bridge protocol 42.22-isocompanion-41.

- For add-on authors: `lf.groups.define` takes `kind = "bandits"` for a bandit camp of one to four people, defined as households are (identities, appearance, kit, weapon, skills, relationship, label, roles by order, `firstDay`/`lastDay`, random or at a fixed home with `protect` and `clear`). An add-on camp is one of Living Fellows' own bandit camps with the add-on's people: hostile, patrolling, challenging you, asking for a toll, surrendering and being taken prisoner.
- A camp's arms come from its people's gear. A firearm in anyone's kit or weapon makes an armed camp, whose toll also asks for ammunition and whose stash holds it; kits with no firearm make a camp that fights hand to hand. If nobody brings gear, the camp is armed by Living Fellows' own rule for the day it appears, and the leader may get Living Fellows' gun.
- A random camp waits for Living Fellows' camp roll and is made first when the roll succeeds; it shares the roll's days, wait and limit. A camp at a fixed home appears the first time you come within 100 meters and doesn't count toward the limit. Camps stay away while bandit camps are turned off in the sandbox options.
- Camp members can be read with `lf.people.get` and send `person.died` and `person.left`, but an add-on's conversations, topics and menu actions are refused for them ("They can't talk right now."). `lf.groups.get` reads a captured member as `prisoner` (with their `person`) while held, `recruited` (with their `companion`) once they join you, and `left` if they walk off; their relationship values apply when they join.
- `person.left` gives the reason `captured` when a camp member is taken prisoner, and `departed` when Living Fellows sends someone of an add-on's group away: a bandit you let go, or a household member who moves on or arrives at your camp as a refugee.
- A group's `where.radius` (1 to 30; default 24 for camps, 20 for households) is how far its people chase from home, and caps a camp's patrol. Fixed: in 0.27.469 a household at a fixed home accepted a radius but chased Living Fellows' 15 meters.
- Fixed: households and camps at a fixed home no longer take a place from Living Fellows' own households and camps. In 0.27.469 a placed household could appear past the limit, but once there it counted toward it.
- New worlds allow up to three bandit camps at once by default (it was one), set by the sandbox option Max bandit camps. A world keeps the setting it was made with.

## 0.27.469 - Add-on groundwork: households from add-ons

Bridge protocol 42.22-isocompanion-41.

- For add-on authors: `lf.groups.define { name, kind = "household", members = { ... } }` adds a household of one to four people. Each member has an `identity` (a gender, and both names or neither; optionally a `personality` and a `background`) and can have an `appearance`, a `kit`, a `weapon`, `skills` and a starting `relationship`, checked as `lf.people.spawn` checks them. A `label` (plain text or a translation key, up to 48 characters) names the household. Each add-on can define four, all add-ons together sixteen.
- An add-on household is one of Living Fellows' own barricaded households with the add-on's people: they barricade, trade, ask for help, take in refugees and can join you like any household. Roles go by order: leader, watch, builder, then residents. Each household appears once per world.
- Without `where`, a household waits for Living Fellows' daily household roll and is made first when the roll succeeds, in a house you have never seen. With `where = { at = { x, y, z }, radius = n }` it appears in the building at that spot the first time you come within 100 meters, on ground-floor squares you can't see at that moment; until then Living Fellows keeps its own groups out of that building. `protect` and `clear` work as for Strange Folk at a fixed home. A household at a fixed home doesn't count toward the households allowed around you, but it still waits for room for its people.
- A member with a `kit` or a `weapon` gets exactly those and none of Living Fellows' gear, so a household that should barricade needs a hammer, planks and nails in someone's kit. A member with neither gets Living Fellows' gear for their role.
- Households stay away while households are turned off in the sandbox options, before their `firstDay` and after their `lastDay` (one that is already there stays). If the add-on is removed, its people leave once nobody can see them; anyone who joined you stays with you.
- `lf.groups.get(name)` reads one of the add-on's households: its `state` (waiting, active, retired, dispersed or destroyed), `discovered`, `standing`, each member's state (waiting, active with their `person`, recruited with their `companion`, left or dead) and its `home`.
- Fixed: a household, bandit or Strange Folk who appeared just as you left (far enough for their area to unload within a few seconds) could keep the game from saving until you went back. Their position is now recorded the moment they appear.

## 0.27.468 - Add-on groundwork: a round for Strange Folk at a fixed home

Bridge protocol 42.22-isocompanion-41.

- For add-on authors: a Strange Folk at a fixed home can take `moves = "route"` with `route = { points = { ... }, hours = { from, to } }`. They walk the points in order, from the first to the last and back to the first, again and again.
- A route has 2 to 16 points, each within the home's `radius`, on any floor. Each point can have a `wait` (0 to 600 seconds), an `emote` (one of the game's emotes) and a `say` line (plain text or a translation key), spoken only when you are on the same floor within 16 meters, and each point's line at most once every 10 in-game minutes.
- `hours` (whole in-game hours, 0 to 23, wrapping past midnight) limit when they walk; outside them they stay at their home square. With no `hours` they walk all day.
- After a fight, or when the hours begin again, they carry on from the nearest point. A point they can't reach in time, or that isn't loaded, is skipped with one line in the support report; if they can't reach any, they wait at home for 30 seconds and try again.

## 0.27.467 - Add-on groundwork: Strange Folk at a fixed home

Bridge protocol 42.22-isocompanion-41.

- For add-on authors: `lf.folk.define` takes `where = { at = { x, y, z }, radius = n }` to put a Strange Folk at a fixed home. They are not part of the random Strange Folk: they don't count toward the number of Strange Folk around at once, don't wait for the days between encounters, and never change when Living Fellows' own Strange Folk appear. They still stay away while Strange Folk are turned off, and until their own `firstDay`.
- A placed Folk appears once, the first time you come within 100 meters of their home and it is loaded: on the home square, or on the nearest clear square within `radius` (1 to 30, default 20) that you can't see at that moment. That works even when you are already inside their house. If the home is in your camp, inside a safehouse, held by another group or protected by an add-on, or there is no clear square, they wait and try again later; the support report says why. They never appear twice, also after their death.
- `moves = "post"` holds the home square; `moves = "pace"` walks the room at the home, or a small round outdoors. A placed Folk chases attackers as far as their radius instead of 20 meters.
- `protect = "room"` or `"building"` shuts the home when the Folk appears, as `lf.places.protect` does, until you first come within 12 meters (no day limit), or until the Folk dies, leaves, joins you or the add-on is gone. `clear = n` clears zombies within n meters (1 to 30) of the home first, out of your sight, as spawn requests do.
- Until a placed Folk has appeared, Living Fellows never puts its own households, bandit camps or Strange Folk in the building that holds their home.
- `lf.folk.get` gives a placed Folk's `home` as `{ x, y, z }`.

## 0.27.466 - Add-on groundwork: protected buildings for add-ons

Bridge protocol 42.22-isocompanion-41.

- For add-on authors: `lf.places.protect` keeps a building shut against zombies until you get there. Every outside door and unbroken window of the building is locked and made far stronger, every part of a double door too, and a door or window left open is closed once nobody can see it (an open garage door stays open). Zombies that open doors cannot open these. Barricaded, padlocked and broken ones are left as they are.
- The protection ends when you come within 12 meters of the building, when the add-on releases it with `lf.places.release`, when the add-on is turned off or missing, or after seven game days. Then each door and window gets back its own lock and its own strength, or less if zombies wore it down. With `scope = "room"`, the doors of the room at the spot are locked as well and stay locked until you reach each one. `lf.places.protectStatus` checks a protection. Each add-on can hold four at once, and all add-ons together sixteen. Protections are saved with the game.
- Living Fellows never puts its own households, Strange Folk or quests in a building an add-on is protecting.
- The Evacuation uses the same protection: the house's outside doors are now locked too, and its windows protected. Before, a zombie that opens doors could walk in through an outside door that was closed but not locked.

## 0.27.465 - API test bench for add-on authors

Bridge protocol 42.22-isocompanion-41.

- New for add-on authors, kept in the repository and never shipped with the mod: the LF API Test Bench, a test add-on with an in-game window. Run all calls every function and event of the add-on API on the bench's own companion and stranger. Each row shows pass, fail, skip or waiting with the reason. Rows that need you say what to do: step out of a circle and back, finish a conversation, or pick an entry on the bench companion's right-click menu. Tests that hurt you, clear zombies or turn the bench companion into a zombie run only if ticked. `scripts\Install-ApiTestBench.ps1` installs it.
- Calls planned for later steps are listed as not built yet. When a step builds one, its row fails until that step adds a real test.
- Fixed, found by the bench: a companion with loose loot to put away kept shelving it item by item after you told them to move somewhere, check a room or use something, and only went once the shelving was done. An add-on's move could run out of time this way. Shelving no longer pulls a companion off one of those orders, as it already didn't for Stay, Guard and camp work. Too much weight, a gift and a weapon to hand over still come first.

## 0.27.464 - Add-on groundwork: Folk backgrounds, skills and status

Bridge protocol 42.22-isocompanion-41.

- For add-on authors: an add-on's Folk can start with one of Living Fellows' backgrounds, set skill levels from 0 to 5, and a starting trust and bond from 0 to 50. They get them once, when they first appear; recruiting them still adds the usual trust on top.
- An add-on can look up one of its own Folk by name: not yet appeared, out in the world, on a trial run with you, recruited, dead, gone, or their story over; whether you have met them; and the add-on's own stage for them. It reads what Living Fellows saved and never searches the world.
- A Folk who joined you and is later dismissed, sent away or killed is now recorded that way on the Folk's own record. Before, they stayed recruited there.
- An add-on Folk's story stage stays the add-on's own when they join you, die or walk off. Before, Living Fellows wrote its own ending over it.

## 0.27.463 - Add-on groundwork: encounter helpers

Bridge protocol 42.22-isocompanion-41.

- For add-on authors: an add-on can show a short thought above your character, in the game's own thought text, in white. One shows at a time, and each add-on waits 10 seconds between thoughts.
- An add-on can give your character a scratch, a laceration or muscle pain, through the game's own wounds and never infected. It can't hurt you below half health, can't wound your neck with a laceration, and can't leave more than two body parts bleeding, so an add-on's scene can't bleed you to death.
- An add-on can send one of its own strangers away. They walk off from you, as people leaving camp do, and once you can no longer see them they are gone. A stranger who is leaving can't be recruited, and still leaves after a reload.

## 0.27.462 - Add-on groundwork: lines and conversations at stops

Bridge protocol 42.22-isocompanion-41.

- For add-on authors: a stop on a companion's route can have the companion say a line, or start one of the add-on's conversations. The line is said when the companion gets there, wherever you are. The conversation starts only if you are within 16 meters, on the same floor, with no danger near. The route then waits until you close it, and the stop's own wait starts after that.
- An escort can end the same way. Once the person has arrived and is a stranger again, they say the line or start the conversation. An escort that ends any other way skips it.
- The add-on hears what happened in `move.reached` and `escort.finished`: the line was said, the conversation opened, or it was skipped, with the reason.
- `lf.companions.moveTo` now answers `companion_busy` when another Living Fellows action holds the companion, such as looting a container. Before, it answered `move_refused`, which means there is no way there.

## 0.27.461 - Add-on groundwork: conversation topics in Talk and right-click menus

Bridge protocol 42.22-isocompanion-41.

- Add-ons can offer a conversation as a topic. On a companion it shows in the Talk tab after Living Fellows' own choices, under Check in, Get to know or Support. On the add-on's own strangers and Folk it shows in the add-on's part of the right-click menu.
- A topic that cannot start now is greyed, and its tooltip says why: "Get within 16 meters to talk.", "Deal with the danger first.", "Move to the same floor to talk.", "Finish this conversation first." or "They can't talk right now."
- An add-on's Folk can open one of its conversations from their own menu.
- Each add-on can offer up to 4 topics, and up to 16 show in all.
- A companion busy with something around camp, such as sitting in a chair, reading or washing up, now stops and comes over when one of these conversations starts. Before, a companion sitting down never came, and the conversation closed after 30 seconds. A sleeping companion is not woken: their topics are greyed with "They can't talk right now."
- Someone walking over to talk no longer picks a spot another person is already standing on. Before, they could keep re-planning beside the player and arrive late. This also applies to Living Fellows' own Talk.
- For these add-on conversations, the walk over now uses the game's own pathfinder. Before, with other people standing near the player and the game busy, the walk could take longer than the 30-second limit.

## 0.27.460 - Add-on groundwork: the conversation window

Bridge protocol 42.22-isocompanion-41.

- Conversations started by add-ons now show in a small window of their own once the person has walked over. The window is titled with their name and shows only the current step: its lines, then one button per choice. The game keeps running while it is open.
- When the add-on's code turns a choice down, the window says "You can't do that now." under the lines and stays on the step.
- The X in the title bar and the Escape key close the conversation. With a gamepad, A picks the highlighted choice and B closes. The window sits low in the middle of the screen, above the Living Fellows panel, and grows wider when a step would not fit the screen's height.

## 0.27.459 - Add-on groundwork: conversations for add-ons

Bridge protocol 42.22-isocompanion-41.

- For add-on authors: `lf.dialogue.define` sets up a small branching conversation while the game loads. Each step shows one to four lines and up to eight choices; a choice moves to another step or ends the conversation. An add-on's own check can hide a choice, and its own code can run when a choice is picked. If that code says no, the conversation stays on the step.
- `lf.dialogue.open` starts one with a companion, or with one of the add-on's own strangers or people, within 16 meters on your floor with no danger near. They walk over as they do for Talk and stay facing you while it lasts. It ends when you close it, when danger comes, when you move 16 meters apart or onto another floor, or when they leave or die. The add-on then hears `dialogue.closed` with the reason. Nothing about an open conversation is saved.
- The window that shows these conversations comes in the next release; this one carries the model and its checks.

## 0.27.458 - Add-on groundwork: zombie clearing for add-ons

Bridge protocol 42.22-isocompanion-41.

- For add-on authors: `lf.places.clear` clears zombies once from a circle on one floor, up to 30 meters from its middle. Zombies you can see, and zombies chasing someone, are left alone; every other zombie inside is removed. The add-on hears `clear.finished` with how many were removed and how many were left, and `lf.places.clearStatus` checks a clear. Each add-on runs one clear at a time and at most ten a game day.
- `lf.people.spawn` takes `clear`, a radius from 1 to 30 meters. The arrival waits for that clear around the spot, then makes its usual checks, so a zombie left close by still stops it.

## 0.27.457 - Add-on groundwork: escorts for add-ons

Bridge protocol 42.22-isocompanion-41.

- For add-on authors: `lf.people.escort` has one of the add-on's own strangers follow you to a spot, riding along and fighting with the squad like a companion on trial. While escorted they talk but take no orders, items, camp jobs or trips; their order options say "They want you to take them to the house on Ash Street first." The escort ends when you both get there, when you leave them more than 100 meters behind for two minutes, when you or they die, or when the add-on's time limit runs out. Then they stay where they are as a stranger. `lf.people.stopEscort` and `lf.people.escortStatus` stop and check an escort, and the add-on hears `escort.finished`. Escorts are saved with the game.

## 0.27.456 - Add-on groundwork: watched spots and place names for add-ons

Bridge protocol 42.22-isocompanion-41.

- For add-on authors: `lf.places.watch` calls back, and sends the add-on `place.entered`, each time the player steps into a circle or a box, about once a second. A watch can be limited to one floor. `lf.places.unwatch` ends it. Each add-on can keep 64 watches, and watches last until the game is closed, so add-ons set them again when the game is ready.
- `lf.places.describe` puts a spot into words from the game's street map and the building there, such as "the house on Ash Street" or "the store 60 meters north of Main Street", along with the parts the phrase is built from.

## 0.27.455 - Add-on groundwork: routes for add-on moves

Bridge protocol 42.22-isocompanion-41.

- For add-on authors: `lf.companions.moveTo` also takes a route of up to 16 points. Each point may hold the companion for up to 10 minutes and play one of the game's emotes, and a route may loop. The add-on hears `move.reached` at each stop and `move.finished` once, when the route ends.
- Each leg of a route gets its own 30 seconds plus 1.5 seconds per meter. A looping route runs until the player gives an order, the add-on calls the new `lf.companions.stopMove`, or a leg fails. The next leg waits while danger is near. A stop's emote plays only when the companion stands still and safe, and is skipped otherwise.
- `lf.companions.moveStatus` now also reports which point the companion is walking to or waiting at, and which round of a loop it is on.

## 0.27.454 - Add-on groundwork: moves, orders and emotes for add-ons

Bridge protocol 42.22-isocompanion-41.

- For add-on authors: `lf.companions.moveTo` sends a recruited companion to a free square the way the player's Move Here does, and `lf.companions.moveStatus` reads the move as pending, arrived, interrupted or failed. The add-on that started the move hears `move.finished` and gets its optional callback once, after the move ends.
- A move replaces only follow, stay, guard, regroup or camp duty. It is refused while the companion is busy with a player's task or another move, in danger, in a vehicle or away on a trip. A new player order always wins. A move that finds no path, or runs past 30 seconds plus 1.5 seconds per meter (at most 5 minutes), fails and the companion stays where it stands.
- `lf.companions.order` gives LF's built-in follow, stay, guard and regroup orders through the same checks as the player's. As with the player's orders, stay and guard inside the camp put the companion on camp duty, and a companion who arrives inside the camp goes on camp duty rather than standing on the square.
- `lf.companions.emote` plays one of the game's 23 stock emotes on a companion, stranger or Strange Folk who stands still with no danger near. Job plans may add an `emote` step.
- A camp worker who cannot stop their job yet now refuses an add-on's order or move outright, rather than taking it later.

## 0.27.453 - Add-on groundwork: item exchange for add-ons

Bridge protocol 42.22-isocompanion-41.

- For add-on authors: `lf.inventory.list` counts the items a companion could hand over, `lf.inventory.exchange` swaps exact items between the player and a companion who is here, and `lf.inventory.status` reads a receipt as unknown, pending, committed or rolled back.
- An exchange moves the original objects, at most eight each way, and only loose items: nothing inside a bag, no bag that holds something, nothing in hand or worn, no favourite, and nothing a loan, keepsake, quest or camp job still holds, on either side.
- Receipts make a repeated request safe: the same receipt and items return the known result without moving anything again, and other items under the same receipt are refused. Each add-on keeps up to 64 committed or pending receipts per save.
- If an exchange fails half way, both sides go back. If that cannot be confirmed, the items stay in recovery, the receipt reads pending, and recovery finishes even after the add-on is removed.
- The add-on that asked hears `inventory.transferred` after the exchange commits; no other add-on does.

## 0.27.452 - Add-on groundwork: companion item exchange

Bridge protocol 42.22-isocompanion-41.

- Groundwork for the add-on item exchange: a recruited companion who is here can now swap exact items with the player through the same checked step and durable recovery as Strange Folk trades. Nothing moves unless both sides have the items; a failure puts the original objects back, or keeps them in recovery until they can be returned, also after a reload.
- A companion never hands over a favourite, an item in hand or worn, a keepsake, a loan, a quest item, or an item a camp job or chore still holds.
- Support lists a pending companion return separately from Folk returns.
- Strange Folk trades work as before; their test now also covers the trader changing between choosing the items and moving them.

## 0.27.451 - Add-on groundwork: relationships

Bridge protocol 42.22-isocompanion-41.

- Groundwork for the add-on API: `lf.companions.adjust` will accept whole-number `trust` and `bond` changes from -10 to 10. Each companion takes at most 10 trust and 10 bond change per game day from all add-ons together; a bigger request is refused with `relationship_limit_reached`. A clamp at 0 or 100 counts only what changed. A later failure in the same request puts trust and bond back.
- Add-ons will see a `relationship` block (trust, bond, score and tier) on recruited companions in `lf.companions.get` and `lf.people.get`, and a `relationship.changed` event each time a recruited companion's trust or bond changes, from play or from an add-on. An order that rolls back sends nothing.
- Spawn requests will be able to set a starting `relationship = { trust, bond }` from 0 to 50.

## 0.27.450 - Add-on groundwork: save data and first load

Bridge protocol 42.22-isocompanion-41.

- Groundwork for the add-on API: add-ons will be able to keep their save data in one table with `lf.save.data(defaults)`, and `game.ready` will tell each add-on whether this is its first load in the save and the world's age in hours.
- The add-on save store now also lists which add-ons have loaded in the save, so a first load is reported once, also for add-ons without saved data.

## 0.27.449 - Add-on API review follow-up

Bridge protocol 42.22-isocompanion-41.

- API: rename `lf.people.bindRecruitment` to `lf.people.setCanRecruit`. Its refusals are now `can_recruit_invalid`, `can_recruit_limit_reached`, `person_not_found` and `person_unavailable`. The API has not been published to the Workshop, so no alias is kept.
- Release tags now also name the add-on API version: `v<version>-pz<game version>-api<API version>`.
- The Lua compile check in the standalone, Workshop and offline-playtest builds no longer fails when the payload paths exceed the Windows command-line limit.
- Test that `sendAway` refuses a companion in the frame `zombify` starts their death, and that an arrival refuses when its square becomes unsafe, seen or overcrowded just before the person appears.

## 0.27.448 - Living Fellows API

Bridge protocol 42.22-isocompanion-41.

- Add companion and stranger lifecycle calls, orders, behaviors, supervised timed actions, and four author examples.

## 0.27.447 - Person interactions and save recovery

Bridge protocol 42.22-isocompanion-41.

- Add guarded person interactions, preserve companion and named-person ownership when add-ons are removed, and add fast read-only person summaries.

## 0.27.446 - Companion adjustments and native departures

Bridge protocol 42.22-isocompanion-41.

- Add verified companion stat and skill changes, exact send-away custody, and native zombification with a saved cooldown.

## 0.27.445 - Companion target rules

Bridge protocol 42.22-isocompanion-41.

- Add read-only companion target rules for ignoring and prioritizing marked zombies, including immediate self-defence and unchanged stock targeting before add-ons register a rule.

## 0.27.444 - Add-on stranger stays and recruitment

Bridge protocol 42.22-isocompanion-41.

- Give add-on strangers their own limited stays and stock Talk recruitment. Record exact named departures and deaths across saves while preserving existing Strange Folk menus.

## 0.27.443 - Native people arrivals

Bridge protocol 42.22-isocompanion-41.

- Unify radio arrivals and add-on person spawning through one native arrival service with saved receipts and verified appearance, gear, and companion ownership.

## 0.27.442 - Decision definitions and missing orders

Bridge protocol 42.22-isocompanion-41.

- Registered stock decisions before seal, restored missing saved orders to the default, and discarded missing decisions before scoring.

## 0.27.441 - Registry-backed companion menus

Bridge protocol 42.22-isocompanion-41.

- Built world companion orders from the stock menu registry while preserving placement, click payloads and eligibility.

## 0.27.440 - Stock order handler registration

Bridge protocol 42.22-isocompanion-41.

- Registered all 47 stock order handlers at their pinned ranks and verified the exact existing apply callbacks.

## 0.27.439 - Stock order contract and baselines

Bridge protocol 42.22-isocompanion-41.

- Pinned the stock order contract, companion menus and decision precedence while preserving existing handlers and gameplay.

## 0.27.438 - Native work kit contract

Bridge protocol 42.22-isocompanion-41.

- Declared five shared native work operations and verified item staging, exact queue ownership, rollback and water limits.

## 0.27.437 - Native visual and personal action owners

Bridge protocol 42.22-isocompanion-41.

- Moved ten native visual, medical, habit, reading and equipment starters to their owners while preserving their action order and ownership checks.

## 0.27.436 - Camp and field native work ownership

Bridge protocol 42.22-isocompanion-41.

- Moved 11 camp, expedition and Log Yard starters to their feature owners and kept native work call order. The live farm probe now retains the bucket transfer between polls.

## 0.27.435 - Native work feature ownership

Bridge protocol 42.22-isocompanion-41.

- Moved 11 fuel, vehicle, farm and medic native starters to their feature owners and kept the same tracked queue and call order.

## 0.27.434 - Native starter fixture seams

Bridge protocol 42.22-isocompanion-41.

- Routed native work fixtures through one test seam and preserved all recorded call-order and policy goldens.

## 0.27.433 - Native work call-order baselines

Bridge protocol 42.22-isocompanion-41.

- Pinned 197 call-order traces across the 32 native companion work starters before moving them into their features.

## 0.27.432 - Add-on translations

Bridge protocol 42.22-isocompanion-41.

- Add-on definitions can use the game translation files for names, labels and dialogue. Text follows the selected language, falls back to English, and saves keep the translation keys.

## 0.27.431 - Unify the prerelease add-on API

Bridge protocol 42.22-isocompanion-41.

- Unified API definition names, field refusals, text and person shapes, updated the author kit and examples, and froze one active API surface.

## 0.27.430 - Add-on examples and author kit

Bridge protocol 42.22-isocompanion-41.

- Added examples for a recruitable Strange Folk trader and a named supply Search, expanded author-kit checks, and surfaced pending Folk item returns in the support report.

## 0.27.429 - Add-on Folk events

Bridge protocol 42.22-isocompanion-41.

- Added queued folk.met and folk.recruited for first meetings and permanent recruitment, using stable Folk and companion IDs.

## 0.27.428 - Add-on Strange Folk

Bridge protocol 42.22-isocompanion-41.

- Register add-on Strange Folk with native placement and movement, guarded dialogue and recruitment, and verified item exchange.

## 0.27.427 - Add-on Search

Bridge protocol 42.22-isocompanion-41.

- Register named add-on supply searches in the existing planner and carry their category through departure and return, including when an add-on is removed.

## 0.27.425 - Recover saves when add-ons are removed

Bridge protocol 42.22-isocompanion-41.

- Keep recruited Strange Folk and preserve stock encounters while missing add-on groups retire unseen and affected expeditions return safely.

## 0.27.424 - Add four Strange Folk movement styles

Bridge protocol 42.22-isocompanion-41.

- Share post, room pacing, landmark roaming and roadside waiting, and preserve Velma movement with a frozen stock trace.

## 0.27.423 - Validate and seal Strange Folk registration

Bridge protocol 42.22-isocompanion-41.

- Validate stock Folk definitions and enable bounded private template registration through the existing encounter scheduler.

## 0.27.422 - Define the Strange Folk contract

Bridge protocol 42.22-isocompanion-41.

- Document Folk fields and callbacks, and centralize first meetings while preserving existing encounter discovery effects.

## 0.27.421 - Unify Search supply categories

Bridge protocol 42.22-isocompanion-41.

- Centralize stock supply and storage rules, and prepare bounded named Search categories without changing stock requests.

## 0.27.420 - Share stock trip templates

Bridge protocol 42.22-isocompanion-41.

- Extract ordinary and Search trip templates and verify engine error logging and gift cancellation during dialog opening.

## 0.27.419 - Freeze Search and Strange Folk baselines

Bridge protocol 42.22-isocompanion-41.

- Record stock supply classification, Search planner choices and the Strange Folk definition and module contract before extending them.

## 0.27.418 - Restore stock engine method calls

Bridge protocol 42.22-isocompanion-41.

- Fix native weapon, burn, tree, recipe, intoxication, light, attack and starter checks, and recover the alcohol flag from the saved dressing type during rollback.

## 0.27.417 - Log resolved engine call exceptions once

Bridge protocol 42.22-isocompanion-41.

- Report the first thrown invocation per engine method name while preserving missing-method silence and call results.

## 0.27.416 - Check engine method names

Bridge protocol 42.22-isocompanion-41.

- Validate string-named engine calls against Build 42.23.0 and remove obsolete fallbacks while keeping their working paths.

## 0.27.415 - Open companion Status once

Bridge protocol 42.22-isocompanion-41.

- Open Status once when a conversation returns its panel, and refresh only the transcript when answering inside Talk.

## 0.27.414 - Check expedition search eligibility once

Bridge protocol 42.22-isocompanion-41.

- Build expedition search orders with one eligibility check per projection, keeping the existing squad selection and cargo rules.

## 0.27.413 - Release gift Stay on dialog failure

Bridge protocol 42.22-isocompanion-41.

- Release the exact temporary Stay when a gift offer fails, preserve accepted gifts through a dialog error, and save the cooldown on the current command state.

## 0.27.412 - Settle medical visits once

Bridge protocol 42.22-isocompanion-41.

- Cancel medical visits once when patients leave camp duty, let other visits proceed after a refusal, and keep expiring medical leases recoverable.

## 0.27.411 - Release temporary pickup radio handles

Bridge protocol 42.22-isocompanion-41.

- Release temporary camp pickup radio handles after checks and calls, and release cached station handles when their pickup context ends.

## 0.27.410 - Camp storage access at transfer

Bridge protocol 42.22-isocompanion-41.

- Recheck camp storage access and item reserves before taking supplies, including changes made while a companion is walking or searching.

## 0.27.409 - Save-safe add-on work

Bridge protocol 42.22-isocompanion-41.

### API

- Keeps running add-on jobs and downtime through saves, caps downtime at 20 minutes, and verifies work limits and cold restore.

## 0.27.408 - Perimeter Walk API example

Bridge protocol 42.22-isocompanion-41.

### API

- Ships the Perimeter Walk example with three camp stops, seated whittling, saved rounds, and add-on removal and reopen checks.

## 0.27.407 - Public work events

Bridge protocol 42.22-isocompanion-41.

### API

- Adds job and downtime events and reports each add-on's registered work and planning cost.

## 0.27.406 - Add-on downtime templates

Bridge protocol 42.22-isocompanion-41.

### API

- Allow add-ons to offer camp downtime activities with verified native poses, per-companion cooldowns, and deferred finish notifications.

## 0.27.405 - Add-on camp snapshots and jobs

Bridge protocol 42.22-isocompanion-41.

### API

- Add the camp snapshot and scheduled add-on jobs with bounded work steps, saved targets, and deferred completion.

## 0.27.404 - Supervised add-on work steps

Bridge protocol 42.22-isocompanion-41.

### API

- Adds supervised movement, native poses, bounded waits and spoken lines for the upcoming camp job and downtime API.

## 0.27.403 - Add-on API baselines

Bridge protocol 42.22-isocompanion-41.

### API

- Freezes API 1.0 examples, checks an empty add-on round trip and measures stock camp work and downtime.

## 0.27.402 - Package J review fixes

Bridge protocol 42.22-isocompanion-41.

- The Preservation planner follows the Chef planner by name, so a planner ranked between them can no longer switch it off. A planner must rank after the planner it follows.
- Tests cover every job-linked item mark held by a job in another saved camp.

## 0.27.401 - Safe unknown job settlement

Bridge protocol 42.22-isocompanion-41.

- Settles unknown camp jobs at restore, releases orphaned item ownership and preserves historical downtime facts.

## 0.27.400 - Camp job admission and downtime kinds

Bridge protocol 42.22-isocompanion-41.

- Declares camp job restore, admission and zone rules by kind and registers downtime activities through one validated catalog.

## 0.27.399 - Per-kind camp job settlement

Bridge protocol 42.22-isocompanion-41.

- Resolves cancellation, retirement and abandonment through late-bound job hooks with the existing outcomes and call order.

## 0.27.398 - Per-kind camp work dispatch

Bridge protocol 42.22-isocompanion-41.

- Dispatches work through each job definition and reads the role planners in their declared owner order.

## 0.27.397 - Validated camp job definitions

Bridge protocol 42.22-isocompanion-41.

- Registers all camp job definitions through one validated catalog that seals before world restore.

## 0.27.396 - Camp job kind baselines

Bridge protocol 42.22-isocompanion-41.

- Pins camp job restore, enqueue, zone and visual behavior, records the kind-dispatch ceiling and measures the worker loop.

## 0.27.395 - API 1.0 review fixes

Bridge protocol 42.22-isocompanion-41.

### API

- `companion.left` now carries the same real-time `at` timestamp as `companion.recruited` and `companion.died`.
- The add-on text check also rejects `mod` and its forms, as Living Fellows' own lines already avoid it.
- The add-on kit and the extended checks run in Windows PowerShell 5.1 again, and the source checks reject scripts that would not.

## 0.27.394 - Modder API 1.0 kit and examples

Bridge protocol 42.22-isocompanion-41.

### API

- Ships the add-on checker, API reference, and frozen event logger and voice pack examples.

## 0.27.393 - Add-on scheduled tasks and support reporting

Bridge protocol 42.22-isocompanion-41.

### API

- Runs add-on tasks after Living Fellows work in the same scheduler lane and reports timings, event drops and retained data.

## 0.27.392 - Persistent add-on save sections

Bridge protocol 42.22-isocompanion-41.

### API

- Stores add-on data separately from the companion save and keeps each section when its add-on is removed.

## 0.27.391 - Companion events and snapshots

Bridge protocol 42.22-isocompanion-41.

### API

- Adds seven queued add-on events and read-only companion snapshots with separate performance tracking.

## 0.27.390 - Public add-on voice topics

Bridge protocol 42.22-isocompanion-41.

### API

- Lets add-ons extend 39 approved voice topics or define their own, with existing speech limits and clean-language alternatives.

## 0.27.389 - Add-on registration and isolation

Bridge protocol 42.22-isocompanion-41.

### API

- Adds the Living Fellows API 1.0 registration module, startup seal and public contract checks.

## 0.27.388 - Add-on test baselines

Bridge protocol 42.22-isocompanion-41.

### API

- Record the zero-add-on timings and pin the add-on loader, unchanged game replays and approved voice text rules.

## 0.27.387 - Lifecycle contracts and transition events

Bridge protocol 42.22-isocompanion-41.

- Declare the ten existing lifecycle contracts and add seven guarded draft notifications for committed companion, order, trip and runtime transitions.

## 0.27.386 - Read-only companion view snapshots

Bridge protocol 42.22-isocompanion-41.

- Project stable companion state on demand from the same observations as the panel, with fresh snapshot tables and hidden trip details protected.

## 0.27.385 - Owned voice registration

Bridge protocol 42.22-isocompanion-41.

- Declare voice-pool owners and validate staged extensions with unchanged built-in dialogue, choices and registration timing.

## 0.27.384 - Native movement and boarding fixes

Bridge protocol 42.22-isocompanion-41.

- Initialize Backstep and Lateral Kite before the first move and refuse boarding when the adapter lacks its board operation. Only the case/board-fallback-to-exit replay row changes.

## 0.27.383 - Voice, panel and lifecycle baselines

Bridge protocol 42.22-isocompanion-41.

- Pin dialogue pools, line choices and companion panel observations, inventory lifecycle calls, and verify six native action boundary cases.

## 0.27.382 - Document the native action layer

Bridge protocol 42.22-isocompanion-41.

- Document the native facade and families, ordered dispatch and combat stages, and the empty dependency ceiling.

## 0.27.381 - Split native attacks into ordered stages

Bridge protocol 42.22-isocompanion-41.

- Extract native strike checks into ordered stages and preserve refusal results, swing cleanup and the exact engine-call trace.

## 0.27.380 - Split native dispatch into ordered routes

Bridge protocol 42.22-isocompanion-41.

- Give native dispatch named admission steps and an ordered, load-time route table while preserving its engine traces.

## 0.27.379 - Remove the final native feature dependencies

Bridge protocol 42.22-isocompanion-41.

- Resolve vehicle, generator and cleaning requester guards through late roles, and keep the native dependency ceiling empty.

## 0.27.378 - Route native camp and care actions through roles

Bridge protocol 42.22-isocompanion-41.

- Moved native exercise, camp crafting, personal care, work transfers, bed exit, wash returns and barricade custody behind declared roles while preserving native action order.

## 0.27.377 - Route native combat and traversal through roles

Bridge protocol 42.22-isocompanion-41.

- Use declared combat, orders, and speech providers for native combat and wall-climb handling while preserving engine call order.

## 0.27.376 - Record native action baselines

Bridge protocol 42.22-isocompanion-41.

- Pin native dispatch and attack traces and add regression checks for role ownership, registration speech colors, and personal writing implements.

## 0.27.375 - Document the core Lua module layers

Bridge protocol 42.22-isocompanion-41.

- Document the role contracts, provider load order, remaining native ceiling and fixture registrations.

## 0.27.374 - Complete the engine core role boundaries

Bridge protocol 42.22-isocompanion-41.

- Route perception, spawn, identities, external NPC checks and registry data through declared roles.

## 0.27.373 - Route vehicle checks through declared roles

Bridge protocol 42.22-isocompanion-41.

- Keep Pickup first in booked vehicle entry, preserve Taxi checks, and route the remaining driving queries through roles.

## 0.27.372 - Route core movement through orders and road roles

Bridge protocol 42.22-isocompanion-41.

- Resolve orders, roads and the remaining movement services through their owning modules, preserving fallback and call order.

## 0.27.371 - Route core camp queries through the camp role

Bridge protocol 42.22-isocompanion-41.

- Resolve the camp owner at call time and preserve movement guards, route scope and existing fallbacks.

## 0.27.370 - Measure and pin the core module boundaries

Bridge protocol 42.22-isocompanion-41.

- Declare the Lua layers, inventory their existing dependencies, and cover the three expedition car replay gaps.

## 0.27.369 - Document the expedition car controller

Bridge protocol 42.22-isocompanion-41.

- Document car states, ordered pulse stages, cold restore and the distinction between saved and runtime fields.

## 0.27.368 - Split expedition car validation and settlement helpers

Bridge protocol 42.22-isocompanion-41.

- Make save validation, restart readiness, recall and remaining vehicle helpers easier to follow while keeping the same save and native behavior.

## 0.27.367 - Split expedition car handlers and name their timers

Bridge protocol 42.22-isocompanion-41.

- Separate boarding, road travel, parking, recovery and unloading stages while preserving their timing and native call order.

## 0.27.366 - Run expedition car updates through ordered pulse steps

Bridge protocol 42.22-isocompanion-41.

- Preserve native driving and unload ordering while reusing the expedition car update context.

## 0.27.365 - Declare expedition car states and their save fields

Bridge protocol 42.22-isocompanion-41.

- Keep state changes and cold-restore overrides in the expedition car controller and verify their state and field contract.

## 0.27.364 - Use active gameplay time for expedition car deadlines

Bridge protocol 42.22-isocompanion-41.

- Preserve boarding, recovery and parking time while paused, including the remaining road recovery budget across a reload.

## 0.27.363 - Finish verified Send Home trips after the car unloads

Bridge protocol 42.22-isocompanion-41.

- Let an on-foot crew hand over cargo after its car streams out once a committed stop receipt proves the handover is safe.

## 0.27.362 - Report car arrival readiness without a false blocker

Bridge protocol 42.22-isocompanion-41.

- Return successful camp and home arrival readiness without a simultaneous unloading warning.

## 0.27.361 - Clear the completed expedition site exit blocker

Bridge protocol 42.22-isocompanion-41.

- Clear the passenger exit warning once the crew unloads successfully at an expedition site.

## 0.27.360 - Record expedition car trip behavior

Bridge protocol 42.22-isocompanion-41.

- Add a replay for expedition car state transitions, native call order, recall and save restoration.
- Document the car state and save contract. Extend combat regression checks to cover the sixth retreat slot and all pooled scoring, pair and retreat contexts.

## 0.27.359 - Clarify combat rescue and claim gates

Bridge protocol 42.22-isocompanion-41.

- Extract rescue, strike point, target claim, doctrine and role gates and document how the combat pipeline fits together.

## 0.27.358 - Run retreat through ordered movement steps

Bridge protocol 42.22-isocompanion-41.

- Extract shared retreat selection, direct movement, route fallback, retreat counters and last-stand defense without changing the approved behavior.

## 0.27.357 - Run overrun assessment through ordered risk terms

Bridge protocol 42.22-isocompanion-41.

- Preserve the original risk sum, threshold adjustments, kiting exceptions and returned assessment through named steps.

## 0.27.356 - Use a leased context for combat pairs

Bridge protocol 42.22-isocompanion-41.

- Collect and score the same target and action pairs through named steps while retaining withdrawal selection and target commitment.

## 0.27.355 - Run target scoring through ordered terms

Bridge protocol 42.22-isocompanion-41.

- Split candidate filtering, score terms, ranking and bounded live validation into named steps with a reused scoring context.

## 0.27.354 - Continue withdrawing past downed contacts

Bridge protocol 42.22-isocompanion-41.

- Skip retreat counters against downed zombies so the companion can continue withdrawing. Standing and crawling contacts still qualify for the existing counters.

## 0.27.353 - Count distinct eligible retreat fallback attempts

Bridge protocol 42.22-isocompanion-41.

- Count each eligible escape square once against the existing four-fallback limit.

## 0.27.352 - Release vetoed shared retreat reservations

Bridge protocol 42.22-isocompanion-41.

- Release a companion's reservation when a door-side or blocked-square rule vetoes its shared retreat square.

## 0.27.351 - Check posture before nearby downed-target sight

Bridge protocol 42.22-isocompanion-41.

- Skip live sight work for standing contacts during the nearby downed-target fallback and keep its existing scores.

## 0.27.350 - Use live attacks for the Avoid emergency exception

Bridge protocol 42.22-isocompanion-41.

- Use live attack evidence for the Avoid emergency exception when available, with the perception fallback for older contacts.

## 0.27.349 - Capture the combat retreat and scoring baseline

Bridge protocol 42.22-isocompanion-41.

- Add deterministic coverage of target scoring, pair selection, overrun and retreat, and gate combat context reuse and action type checks.

## 0.27.348 - Finish the combat action type refactor

Bridge protocol 42.22-isocompanion-41.

- Use action policies for combat bookkeeping, guard movement and local kiting while preserving the approved combat behavior.

## 0.27.347 - Run combat updates through ordered stages

Bridge protocol 42.22-isocompanion-41.

- Use named combat update stages with reused per-companion state and the original early exits.

## 0.27.346 - Collect combat offers through ordered providers

Bridge protocol 42.22-isocompanion-41.

- Gather combat offers in the original order through smaller providers that share the same scoring inputs.

## 0.27.345 - Dispatch combat through action executors

Bridge protocol 42.22-isocompanion-41.

- Route action execution through named type handlers and keep withdrawal, guard movement and strike checks in their existing order.

## 0.27.344 - Declare the combat action type contract

Bridge protocol 42.22-isocompanion-41.

- Declare the 12 combat action types and check all shared branches and offer constructors against the audited baseline.

## 0.27.343 - Cancel blocked floor strikes after a shove

Bridge protocol 42.22-isocompanion-41.

- Clear a shove follow-up when a protected actor blocks the floor strike so combat can pick another action immediately.

## 0.27.342 - Check the floor lane during last stand

Bridge protocol 42.22-isocompanion-41.

- Use floor-attack clearance for last-stand strikes at crawling and grounded zombies, including when a prone friendly blocks the lane.

## 0.27.341 - Check the shove lane during emergency breakout

Bridge protocol 42.22-isocompanion-41.

- Use ordinary bare-handed clearance for emergency breakout shoves so companions choose another escape step if a friendly blocks the shove.

## 0.27.340 - Count accepted early melee swings

Bridge protocol 42.22-isocompanion-41.

- Give an accepted early melee swing the same offense credit as other accepted strikes.

## 0.27.339 - Capture combat action baseline

Bridge protocol 42.22-isocompanion-41.

- Capture action execution, offer ordering, update bookkeeping and external readers before the combat refactor.

## 0.27.338 - Count activity-type checks honestly and bound refused cleaning cancellation

Bridge protocol 42.22-isocompanion-41.

- Cleaning keeps its claims through a refused native cancellation for at most 30 seconds, then releases them.
- The Downtime source check counts lookups by a named activity through every registry query, and the reads of properties or projections that select only one activity.
- The expedition source check counts named rows through `of` and `forRequest`, and work-block reads on mission, record, context, value, delivery and debrief tables. The newly counted references are recorded as exceptions that can only go down.
- Group the expedition trip-type helpers into tables, which lowers that module's file-scope locals from 180 to 123.

## 0.27.337 - 0.27.337 Complete the downtime activity lifecycle refactor

Bridge protocol 42.22-isocompanion-41.

- Route downtime polling, approach, holding and release through the activity definitions.

## 0.27.336 - 0.27.336 Bind downtime preparation, entry and completion hooks

Bridge protocol 42.22-isocompanion-41.

- Bind preparation, entry and completion through the activity definitions.

## 0.27.335 - 0.27.335 Route downtime offers through ordered providers

Bridge protocol 42.22-isocompanion-41.

- Route downtime offers through ordered providers and reuse the existing cooling rules.

## 0.27.334 - 0.27.334 Give Study and Respect their own activity owners

Bridge protocol 42.22-isocompanion-41.

- Move corpse study and paying respects into their own activity owners.

## 0.27.333 - 0.27.333 Declare the downtime activity contract

Bridge protocol 42.22-isocompanion-41.

- Declare the 29 downtime activities, their runtime flags and a source check for activity-specific branches.

## 0.27.332 - 0.27.332 Keep cleaning owned until native cancellation succeeds

Bridge protocol 42.22-isocompanion-41.

- Keep the exact cleaning action and supplies reserved while native cancellation is pending.

## 0.27.331 - 0.27.331 Release reservations when care cannot start

Bridge protocol 42.22-isocompanion-41.

- Release exact care reservations when a dry shower or unavailable native wash refuses to start.

## 0.27.330 - 0.27.330 Keep habit capability checks read-only

Bridge protocol 42.22-isocompanion-41.

- Keep smoke and drink capability checks from writing saved habit defaults.

## 0.27.329 - 0.27.329 Enforce the radio setup cooldown

Bridge protocol 42.22-isocompanion-41.

- Enforce the two-minute cooldown before companions offer radio setup again.

## 0.27.328 - 0.27.328 Pin the downtime activity baseline

Bridge protocol 42.22-isocompanion-41.

- Pin the downtime activity baseline.

## 0.27.327 - 0.27.327 Route expedition radio, travel and status through trip policies

Bridge protocol 42.22-isocompanion-41.

- Route expedition radio, travel and status through trip policies.

## 0.27.326 - Move expedition departure and site work into trip policies

Bridge protocol 42.22-isocompanion-41.

- Share expedition preparation and return routing. Keep gear, cargo, work windows and cleanup with their trip types while preserving the original priorities.

## 0.27.325 - Restore readable expedition type checks

Bridge protocol 42.22-isocompanion-41.

- Restore direct expedition fields and literals. Count aliased trip checks, retain per-function ceilings, and keep replayed behavior, saves and player text unchanged.

## 0.27.324 - Keep voice memory for companions

Bridge protocol 42.22-isocompanion-41.

- Strange Folk who have not joined no longer add their encounter lines to voice memory. The save keeps memory for at most 64 speakers and never frees a place, so each folk speaker took one permanently. A companion recruited after that point kept no memory of its own lines or of its time together, so it repeated itself more and its background stories never unlocked. Encounter lines keep their Dialogue timing, and joined folk still remember what they say.

## 0.27.323 - Complete expedition trip type migration

Bridge protocol 42.22-isocompanion-41.

- Use the trip definitions for planner and delivery presentation, enforce the strict source checks, and document the expedition type, phase and save contracts.

## 0.27.322 - Use a shared expedition save schema table

Bridge protocol 42.22-isocompanion-41.

- Route historical expedition saves through one schema table and share it with export. Keep specialized Wood, Fuel and Send Home restore behavior with their trip owners.

## 0.27.321 - Centralize expedition phase transitions

Bridge protocol 42.22-isocompanion-41.

- Declare the scout phases and their transitions in one place. Split the expedition pulse into ordered steps and keep legacy save phases and public behavior intact.

## 0.27.320 - Use trip policies for expedition launch and return

Bridge protocol 42.22-isocompanion-41.

- Use the shared trip definitions for launch validation, repeat plans, camp delivery and debriefs. Move Trap Line ownership into its own module while preserving the public behavior.

## 0.27.319 - Centralize expedition trip type definitions

Bridge protocol 42.22-isocompanion-41.

- Use one definition for each expedition trip type across the planner, map, radio and saved-trip restore. Preserve existing behavior, save data and player text.

## 0.27.318 - Keep Wood and Fuel in vehicle recovery after reload

Bridge protocol 42.22-isocompanion-41.

- Restore Wood and Fuel expeditions in interrupted vehicle recovery when needed while preserving normal Wood gear preparation and exact cargo custody.

## 0.27.317 - Require complete Trap Line debriefs

Bridge protocol 42.22-isocompanion-41.

- Discard incomplete older Trap Line reports whose work record is missing while keeping valid map notes, pending deliveries and active expeditions available.

## 0.27.316 - Reload expeditions during vehicle holds and boarding rollback

Bridge protocol 42.22-isocompanion-41.

- Restore valid Fuel and Send Home saves during vehicle holds and failed boarding recovery while retaining the saved vehicle leg and existing safety checks.

## 0.27.315 - Isolate expedition recovery from companion decisions

Bridge protocol 42.22-isocompanion-41.

- Pause repeated expedition errors in their own recovery circuit so Base Watch and other companion work can continue. Retain logged failures and avoid allocating a results table during each protected update.

## 0.27.314 - Keep walking squads at the rendezvous on repeat Return

Bridge protocol 42.22-isocompanion-41.

- Repeat radio Return orders keep a waiting walking squad at its existing rendezvous and display the existing already-returning message. Vehicle return work can continue through its normal controller.

## 0.27.313 - Restore fuel expeditions walking after car abandonment

Bridge protocol 42.22-isocompanion-41.

- Resume valid Fuel trips saved on foot after abandoning a car, including their exact containers, fuel amounts and vehicle custody.

## 0.27.312 - Validate fuel data before dispatching a map expedition

Bridge protocol 42.22-isocompanion-41.

- Reject a Fuel map launch with missing or malformed fuel details through ordinary plan validation, before assigning a companion or claiming the expedition view.

## 0.27.311 - Resume abandoned expedition car trips on foot

Bridge protocol 42.22-isocompanion-41.

- Keep a squad on foot when it reloads after leaving its car behind. Preserve the saved car identity and walking leg, including older saves that incorrectly recorded Drive mode.

## 0.27.310 - Check camp delivery capacity before expeditions depart

Bridge protocol 42.22-isocompanion-41.

- Refuse dispatch when a marked camp cannot accept another delivery. Keep existing receipts, allow ordinary delivery history to be replaced at eligible rendezvous, and show how to free space in the planner.

## 0.27.309 - Pin the expedition behavior baseline

Bridge protocol 42.22-isocompanion-41.

- Add a deterministic replay for all eight expedition trip types, including historical saves, radio orders, deliveries and planner text. Record current discrepancies before the expedition refactor.

## 0.27.307 - Cut repeated Follow target and terrain checks

Bridge protocol 42.22-isocompanion-41.

- Follow now checks formation candidates in their original order without building a temporary list, reuses terrain observations inside a single route proof, and checks movement clearance once per step. Formation rules and navigation timing are unchanged.

## 0.27.306 - Measure Follow decisions by stage

Bridge protocol 42.22-isocompanion-41.

- Added opt-in Follow profiling for formation selection, holding position, movement mode, and route requests. Navigation timing now records fractional milliseconds. Follow rules, movement timing and frame budgets are unchanged.

## 0.27.305 - Record Strange Folk encounter speech through Dialogue

Bridge protocol 42.22-isocompanion-41.

- Strange Folk encounter lines now register with the same Dialogue timing and voice memory as camp speech. Existing lines, speakers, profanity variants and encounter timing are preserved.

## 0.27.304 - Move Strange Folk setup and lifecycle dispatch into their owners

Bridge protocol 42.22-isocompanion-41.

- Moved resident setup, debug spawn placement, and encounter lifecycle rules onto Strange Folk definitions and their modules. The registry check now requires zero hard-coded Folk IDs outside the definitions. The frozen encounter and decision replays are unchanged.

## 0.27.303 - Move Strange Folk site and equipment rules onto definitions

Bridge protocol 42.22-isocompanion-41.

- Moved Strange Folk room matching, site rules, first-member kits and approach distances onto their definitions. The encounter replay preserves the existing routes and outcomes, and Source CI checks for new hard-coded Folk IDs outside the registry.

## 0.27.302 - Record the Strange Folk registry baseline

Bridge protocol 42.22-isocompanion-41.

- Freeze the existing room, site, setup, equipment, approach, debug-spawn and hook behavior for all 82 Strange Folk definitions.

## 0.27.301 - Finish the live configuration contract

Bridge protocol 42.22-isocompanion-41.

- Remove duplicate catalog fallbacks and check for new ones. Public config section reads now preserve false values for add-ons.

## 0.27.300 - Honor the sandbox Nicknames switch

Bridge protocol 42.22-isocompanion-41.

- Disabling nicknames now stops automatic introductions and new earned nickname activity. Saved names and replies already in progress are kept.

## 0.27.299 - Enforce one live configuration catalog

Bridge protocol 42.22-isocompanion-41.

- Complete flat catalog reads, remove the empty exception list and reject duplicate defaults, reader wrappers and internal section aliases in Source CI.

## 0.27.298 - Use live catalog values for camp work

Bridge protocol 42.22-isocompanion-41.

- Read camp, production, animal, logistics and work voice settings from the loaded catalog while retaining their existing limits and retries.

## 0.27.297 - Use live catalog values in combat and navigation

Bridge protocol 42.22-isocompanion-41.

- Read combat, senses, navigation, traversal and performance values from the loaded catalog while preserving thresholds and movement policy.

## 0.27.296 - Load the real config in gameplay tests

Bridge protocol 42.22-isocompanion-41.

- Use a shared test override API, keep live sandbox refresh and debug switches working, and simplify the frequent config lookup path.

## 0.27.295 - Align companion settings with the config catalog

Bridge protocol 42.22-isocompanion-41.

- Record implicit game settings in the catalog, align fallback values and test the Work timeout at the actual 90-second boundary.

## 0.27.294 - Check the Lua configuration catalog in Source CI

Bridge protocol 42.22-isocompanion-41.

- Validate catalog keys, aliases and defaults in Source CI with a list of existing exceptions that shrinks as they are fixed.

## 0.27.293 - Check decision context cleanup

Bridge protocol 42.22-isocompanion-41.

- Verify released decision contexts and use a pooled context for Tactical orders. The existing decision results and patrol rules stay the same.

## 0.27.292 - Organize companion Work setup and actions

Bridge protocol 42.22-isocompanion-41.

- Work runs ordered setup before dispatching barricade, removal and dismantling to their existing progression and start rules.

## 0.27.291 - Dispatch tactical orders by kind

Bridge protocol 42.22-isocompanion-41.

- Tactical order handlers keep the existing target, shelter, guard, room and interaction rules.

## 0.27.290 - Organize Follow and vehicle exit

Bridge protocol 42.22-isocompanion-41.

- Follow uses named vehicle, formation and route stages. Shared stopped-car checks retain each seat policy and exit reason.

## 0.27.289 - Order companion activity holds

Bridge protocol 42.22-isocompanion-41.

- Named hold stages and owned work polls preserve the original order, urgency checks and intent.

## 0.27.288 - Record legacy decision delegates

Bridge protocol 42.22-isocompanion-41.

- The stock delegate replay records exact arguments, state and timing for owned activity, Follow, Tactical and Work.

## 0.27.287 - Verify companion decision and retry contracts

Bridge protocol 42.22-isocompanion-41.

- Declare decision-stage writes, candidate data dependencies, owner keys, and camp retry policy so the existing behaviour can be checked.

## 0.27.286 - Keep companion names moving with the world

Bridge protocol 42.22-isocompanion-41.

- Overhead names now use the world-text render pass, so they stay aligned with their companions as the camera moves.

## 0.27.285 - Finish companion activity handoffs

Bridge protocol 42.22-isocompanion-41.

- Owned activity and deferred survival now publish distinct keys. The companion panel shows an emergency vehicle exit while it is happening.

## 0.27.284 - Stop prior decisions carrying through activity holds

Bridge protocol 42.22-isocompanion-41.

- Vehicle exit policy, death and pending driving stops each publish their own activity key so the previous choice loses its hysteresis bonus.

## 0.27.283 - Keep decisions running after observer errors

Bridge protocol 42.22-isocompanion-41.

- Conversation, field work, habits and stair observers can fail without skipping the companion decision.

## 0.27.282 - Order decision handoffs and cleanup

Bridge protocol 42.22-isocompanion-41.

- Each decision cleanup declares when it runs and how to handle failure. The existing leave order and outcomes stay the same.

## 0.27.281 - Feature-owned decision offers

Bridge protocol 42.22-isocompanion-41.

- Conversation, infection response, water refills, expedition deliveries, field work, camp alarms, camp work, and borrowed-tool returns now offer decisions from their own features. Existing offer order and scores are preserved.

## 0.27.280 - Order companion decision offers

Bridge protocol 42.22-isocompanion-41.

- The evaluator runs named candidate offers in their original order with the same priority and tie rules.

## 0.27.279 - Order the companion decision preamble

Bridge protocol 42.22-isocompanion-41.

- Companion observers and activity holds run in their original order through named stages.

## 0.27.278 - Record companion decision behavior

Bridge protocol 42.22-isocompanion-41.

- Added end-to-end reference tests for companion decisions, ordered offers, and cleanup behavior.

## 0.27.277 - Limit trap retry fallback to Trap jobs

Bridge protocol 42.22-isocompanion-41.

- Trap failure reasons classify otherwise unhandled Trap work. Camp crafting and trap-supply jobs use their own terminal results.

## 0.27.276 - Pause uncertain camp jobs after six failures

Bridge protocol 42.22-isocompanion-41.

- Uncertain camp crafting, forage and trap-supply failures now wait at least one minute between tries. After six failures they wait for the player to review the work and retry.

## 0.27.275 - Use the saved camp job blocker for retries

Bridge protocol 42.22-isocompanion-41.

- Retry checks use the failure reason saved on the job. Empty and overlong reasons now follow the same policy in every retry check.

## 0.27.274 - Unify retry status and recovery readers

Bridge protocol 42.22-isocompanion-41.

- Manual Retry, camp access recovery, companion status and EMMA use the shared retry rules. Existing retry behavior is preserved.

## 0.27.273 - Declare ordered camp job retry rules

Bridge protocol 42.22-isocompanion-41.

- Camp retry reasons now use ordered rules in the shared job registry. The previous retry outcomes still match.

## 0.27.272 - Centralize camp job retry decisions

Bridge protocol 42.22-isocompanion-41.

- Camp work shares one retry evaluation and one due check across job claims and status while preserving existing timing.

## 0.27.271 - Record camp job retry behavior

Bridge protocol 42.22-isocompanion-41.

- Added a reference matrix for camp job retry timing, parking, manual Retry and recovery across job types and failure reasons.

## 0.27.270 - Retry missing Chef actions normally

Bridge protocol 42.22-isocompanion-41.

- Chefs use the normal retry when a native cooking action cannot be created. Queue errors still get the one-hour recovery delay.

## 0.27.269 - Show pending sorting handoffs

Bridge protocol 42.22-isocompanion-41.

- Workers keep the next job reserved while their previous sorting pose releases. The status panel shows the handoff.

## 0.27.268 - Queue floor jobs until Floor Sort is ready

Bridge protocol 42.22-isocompanion-41.

- Floor sorting jobs wait in the queue while their owner cannot update. Other camp jobs remain available.

## 0.27.267 - Recover unavailable batch sorting

Bridge protocol 42.22-isocompanion-41.

- New camp sorting can use ordinary item transfers when SortBatch is unavailable. Existing batches retain their items and claims for recovery.

## 0.27.266 - Recover unavailable camp radio work

Bridge protocol 42.22-isocompanion-41.

- Radio jobs pause when Radio Work is unavailable and preserve saved search progress for recovery.

## 0.27.265 - Camp worker stages

Bridge protocol 42.22-isocompanion-41.

- Camp workers now run ordered pre-claim stages with role-specific planning rules.

## 0.27.264 - Camp worker cancellation

Bridge protocol 42.22-isocompanion-41.

- Camp worker cancellation now declares participant order and checks that each job owner has a cleanup route.

## 0.27.263 - Camp job retry policy

Bridge protocol 42.22-isocompanion-41.

- Camp job definitions now declare their longer retry delays and missing-state recovery rules.

## 0.27.262 - Camp worker dispatch

Bridge protocol 42.22-isocompanion-41.

- Camp jobs use one dispatch table for their handlers, completion and retry eligibility.

## 0.27.261 - Camp worker loop baseline

Bridge protocol 42.22-isocompanion-41.

- Added regression coverage for camp worker scheduling, job dispatch, retries and cancellation.

## 0.27.260 - Cooks notice a cold oven

Bridge protocol 42.22-isocompanion-41.

- A Chef waiting on a meal now notices when the oven is switched off, whether by you, a stove timer or the camp's oven cleanup. They take the unfinished meal out and find heat again instead of waiting forever.
- Idle residents check for an oven cleanup chore only when one is queued, so a Chef cooking with an oven no longer adds a second job search for everyone else.
- A group order that changes a Chef's role or duty now checks the hot-oven guard before changing anyone.
- When abandoning camp needs a resident who is out of reach, the camp says they are away instead of saying they are finishing a task.

## 0.27.259 - Shut down orphaned camp ovens

Bridge protocol 42.22-isocompanion-41.

- When a Chef is gone and their oven has no successor, an on-duty resident can turn it off through the native stove action. Camp-owned ovens retain their exact identity across saves. Ovens already lit by someone else remain theirs.
- Group orders check every Farmer for unsettled livestock work before cancelling anyone's jobs or releasing their leases.

## 0.27.258 - Settle livestock work when Farmers leave duty

Bridge protocol 42.22-isocompanion-41.

- Cancel idle animal jobs assigned to a departing Farmer and release clean leases for another Farmer. When there is an active animal job or cargo to put away, the Farmer finishes that work before you can change their role or take them off duty.

## 0.27.257 - Settle blocked jobs when abandoning camp

Bridge protocol 42.22-isocompanion-41.

- Abandoning camp can settle an idle blueprint, withdrawn Chef supplies, locked trunk cargo and an identified dressing batch. Carried items stay with their worker. Active native work, unverified custody and hot equipment still wait for safe settlement.

## 0.27.256 - Resolve reviewed preservation batches

Bridge protocol 42.22-isocompanion-41.

- Retry on a reviewed drying or jarring batch uses normal cancellation and leaves the exact items in place. An owned oven must be loaded and off before the batch ends.

## 0.27.255 - Shared custody mark writer

Bridge protocol 42.22-isocompanion-41.

- Write preservation, refuel and upkeep custody markers through a shared exact-holder check. Live holders stay protected and known stale records can be reclaimed.

## 0.27.254 - Camp abandonment declarations

Bridge protocol 42.22-isocompanion-41.

- Declare job-specific abandonment steps and keep the existing order of safety checks, farm recovery, order cancellation and resident release.

## 0.27.253 - Job role settlement declarations

Bridge protocol 42.22-isocompanion-41.

- Declare role-loss checks and job settlement rules beside each camp job type. Existing release and cancellation behavior is verified against the settlement matrix.

## 0.27.252 - Camp job settlement baseline

Bridge protocol 42.22-isocompanion-41.

- Record camp job cancellation, retry, role changes, death, abandonment and custody through the real job owners. Track existing settlement gaps as a test baseline.

## 0.27.251 - Preservation batches you can always cancel

Bridge protocol 42.22-isocompanion-41.

- You can cancel a preservation batch at any stage. Whatever the Chef carries or the rack holds stays where it is for you to collect. The one exception is a batch whose oven is still on: turn the oven off first. Abandoning the camp no longer waits for a drying rack.
- A Chef who changes role or goes off duty ends the batch they are carrying. A rack they were only checking goes back to the queue for another Chef. Before, such a batch could stay stuck for good.
- Ingredients from a cancelled batch can go into the next one. Before, they sent every later batch that picked them to review.

## 0.27.250 - Camp food preservation

Bridge protocol 42.22-isocompanion-41.

- Mark preservation supplies, a reserve container and any drying racks at camp. An on-duty Chef can dry herbs and grain or prepare stock jars when meal work allows.
- Dried culinary ingredients go to the pantry. Grain and cooked sealed jars go to the player-managed reserve.
- Preservation uses the game's drying and cooking timers. The camp queue tracks unfinished batches and shows when they need storage or player review.

## 0.27.249 - Help a friend in contact

Bridge protocol 42.22-isocompanion-41.

- Stop fellows fleeing a crowd that is not after them. A zombie on its way to somebody else, who is nearer to it than the fellow by more than the targeting switch margin (0.75 m, plus a quarter metre to spare), no longer counts toward the fellow's overrun, encirclement or close-pressure checks. It is still a target the fellow can strike. Before this, one pile on a friend sent everyone within reach of it into retreat. Fellows now spend about 7 percent of a sixteen-fellow fight backing away instead of 22 percent; losses are unchanged.
- Send free fellows to a friend under attack. A fit fellow (health 70 or more) with no zombie after it walks up to a zombie biting a friend within 6 m and strikes it from the far side, at the edge of its reach, where the friend is out of the swing. At most two helpers go to one zombie. A zombie that turns on the helper, or a loose one coming near, sends it back to its own defence. Before this, the friendly-fire check refused every swing at a zombie within 0.9 m of a friend, so a fellow under a pile fought alone while healthy friends held range or backed away.
- Let a fit fellow land a swing on the zombie in front before stepping back, while kiting or withdrawing, with any melee weapon up to axe weight. A short blade still waits when a second zombie could arrive during its recovery; a sledgehammer or a slow shovel steps back without the swing.
- Swing where the body faces. Build 42 aims a melee swing or a shove along the body's animated look, not along the direction the attack sets, and the body takes a moment to come round. A swing started mid-turn missed its zombie and struck whoever stood where the body pointed: every friendly hit recorded in a three-fight trace was inside the weapon's cone from the body's look, and seven of thirteen were 50 to 145 degrees off the zombie. When a friend stands anywhere the turning body could swing, from where it looks now round to the zombie, a fellow now holds its swing, aimed, until its body is within 30 degrees of the zombie, for at most 1.2 s. With nobody in that arc it swings on the turn as before, since the body usually comes round during the wind-up; waiting for every turn cost about 13 s per fight.
- Step round to a clear side instead of holding a swing. A fellow whose swing would catch a friend walks round its zombie, a quarter turn at most, to the nearest spot with no friend in the blow, and keeps to that side for 1.5 s. A fellow walking up to a zombie already busy with a friend aims for such a spot from the start. On the way it keeps 1 m from zombies busy with somebody else and counts only bodies within 0.5 m of its line. Before this, five or more fellows could stand round one pile holding their swings.
- Strike another zombie in reach that is clear. A fellow held off its zombie by a friend first switches to another upright zombie within its weapon's reach with no friend in the blow, checking at most three.
- Make room round a crowded zombie. A fellow held off a standing zombie by a friend, with no clear side to step to and two or more other fellows within 1.5 m of the zombie, steps back to 1.8 m from it and waits there for 2 s, unless the zombie is after it or the player. The fellow it bites gets room to fight it off, and the others come back as the ring thins. Before this, six fellows could stand round the last zombie of a fight for most of a minute, each holding its swing for a friend across it.
- Judge friendly fire as the engine does. A swing is held for a friend inside the weapon's cone and reach, with 10 degrees and 0.3 m to spare, and only when the friend's posture matches the blow: a floor attack for a friend lying down, an upright swing for one standing; a friend falling or getting up counts both ways. A shove is judged by the bare-handed arc (60 degrees, 1.1 m), wider than a crowbar's. A friend moving faster than 0.3 m/s is also judged where it will be 0.4 s later. Before this, a fixed 0.9 m lane held swings that could not reach a friend and let through shoves that could.
- Dress a bleeding wound in a lull in the fight. A fellow at critical health (35 or less) that is bleeding now dresses the wound when no zombie is close, instead of fighting on until it bleeds out. A bleeding fellow that can dress its own wound takes it over from a friend still walking to it, and fellows no longer walk to a friend still in its own fight unless it is down. In sixteen-fellow fights, helpers from up to 16 m away took turns claiming each bleeding fighter and none finished, while the claim kept the fighter from dressing the wound itself; bleed-outs were about a third of the losses.
- Shove a zombie off when a friend blocks the swing. A fellow whose swing at the zombie on it is held because a friend is in the blow now shoves that zombie instead, if the shove is clear. A shove is bare-handed with a 1.1 m reach against a crowbar's 1.65 m, so a friend fighting the same zombie from its far side is out of it. Live, fellows that died had spent 42-47 percent of the time a zombie was on them holding a blocked swing, and survivors 22-28 percent.
- Judge a shove and a stomp the same way when they run as when they are chosen. The last friendly-fire check before a shove judged it as a swing of the weapon in hand, so a shove the choice had cleared was refused. A stomp was judged as a standing swing, by friends standing near it rather than any lying on the floor.
- Dress the fastest bleed first. A fellow dressing its own wounds, or a friend's, took them in order of a severity score where a bite counts 35 and a cut 8. So a fellow with a bitten hand and a cut neck dressed the hand first, while the neck bled about seven times as fast. Fellows now go by the game's own bleeding time for each wound, which already includes the body part.
- Get the full yield of rags from torn clothing. A fellow with no dressing that tears a garment now gets the rags the game gives a player, one per body part the garment covers less its holes and patches, at least two when it can, plus half its Tailoring level, each dirty with a chance equal to the garment's dirt plus blood. It dresses the wound with the first and keeps the rest for the next wound. Before this it got one rag per garment, so a fellow with four bleeding wounds tore four garments, about 6 s per wound, and bled out between them.
- Retreat straight to a near exit. A fellow retreating to an open square within 3.5 m, with no zombie within 0.8 m of the way ahead, walks straight there without waiting for a route search.
- Sixteen armed fellows against ten zombies on open ground, 90 s fights. On 0.27.248 the wave fell in about 67 s and one fellow was lost per fight. The friend rescue cut that to about 46 s over sixteen fights, but losses stayed at one per fight and friends were hit two to three times per fight. This release, over seven fights: six waves cleared in about 49 s, 0.71 fellows lost per fight and 0.7 friendly hits per fight, with no deaths in the 30 s after a clear. One wave was left with a zombie standing 14 m off after its target died. The best build along the way lost 0.44 per fight over 32 fights. Half a fellow per fight is the target and is not yet proven. Write-up in docs/combat-study-0.27.249.txt.

## 0.27.248 - Reduce Stay furniture scan work

Bridge protocol 42.22-isocompanion-41.

- Skip furniture metadata reads when the native seating catalogue and bed geometry rule out the object.
- Read the observer room once per scan while preserving chair reservations, sleep tiers and scan limits.

## 0.27.247 - Reduce repeated perception checks

Bridge protocol 42.22-isocompanion-41.

- Reuse the stock observer party check while collecting nearby allies, with the normal relationship path for other actors.
- Share directed barrier facts across a visual validation slice and recheck native sight and attack rules for every contact.

## 0.27.246 - Reuse melee kiting proofs

Bridge protocol 42.22-isocompanion-41.

- Reuse matching melee kiting proofs during one combat decision, including reasons for rejected lanes.
- Recheck when the target, weapon, readiness or combat movement can change the proof.

## 0.27.245 - Reuse combat topology reads

Bridge protocol 42.22-isocompanion-41.

- Reuse topology reads between combat scoring phases and refresh them before scoring resumes after an attempted world action.
- Keep timed traversal proofs live and retain the existing topology cache limit.

## 0.27.244 - Record combat and downtime behavior baselines

Bridge protocol 42.22-isocompanion-41.

- Record combat scoring and Stay furniture choices in the stock game test suite.
- Measure repeated topology and kiting work in an isolated combat benchmark.

## 0.27.243 - Reduce companion faction checks

Bridge protocol 42.22-isocompanion-41.

- Resolve ordinary party relationships directly when both companions are recruited and unaffiliated.
- Exercise party targeting, player conflicts and same-frame membership changes in the stock game test matrix.

## 0.27.242 - Faster companion rescue checks

Bridge protocol 42.22-isocompanion-41.

- Read nearby allies with the existing assessment cache before checking casualty relationships, care groups and travel routes.

## 0.27.241 - Check greeting candidates once per pulse

Bridge protocol 42.22-isocompanion-41.

- Skip recruited companions when choosing a stranger to greet.
- Reuse eligibility checks across eligible speakers during one greeting pulse and preserve player nickname opportunities.

## 0.27.240 - Skip ineligible companion scene pairs

Bridge protocol 42.22-isocompanion-41.

- Check the field scene hour once and skip pairs that cannot start an ordinary scene.
- Preserve companion ordering and let nearby companions outside camp join an eligible camp scene.

## 0.27.239 - Companion CPU behavior baselines

Bridge protocol 42.22-isocompanion-41.

- Capture allegiance, rescue, and banter behavior and verify pair-scan counts with stock game Lua.

## 0.27.238 - Consistent companion frame budget defaults

Bridge protocol 42.22-isocompanion-41.

- Use the configured 3 ms frame budget as the fallback and document the same target.

## 0.27.237 - Guard missing expedition cleanup

Bridge protocol 42.22-isocompanion-41.

- Companions can switch away from expedition force entry or foraging if the Expedition controller is unavailable.

## 0.27.236 - Companion decision cleanup diagnostics

Bridge protocol 42.22-isocompanion-41.

- Log refused field work, fishing, fishing preparation, water refill, and travel rescue cleanups while the next decision continues.
- Preserve exception propagation when a cleanup throws.

## 0.27.235 - Handle unavailable decision controllers

Bridge protocol 42.22-isocompanion-41.

- Seven companion decision adapters report an unavailable controller when its module is absent, so a returning module can resume immediately.
- Missing methods and controller errors still use the existing circuit breaker. The decision matrix verifies both cases and recovery after repeated absence.

## 0.27.234 - Expedition decision candidates

Bridge protocol 42.22-isocompanion-41.

- Let Expedition offer its own decisions while preserving their admission rules, scores, and preparation order.

## 0.27.233 - Downtime owns its activity holds

Bridge protocol 42.22-isocompanion-41.

- Move downtime activity polling, camp-job release and seated conversation handling into Downtime.

## 0.27.232 - Ordered activity ownership

Bridge protocol 42.22-isocompanion-41.

- Poll companion activity owners in their established priority order, retaining the rollback marker and controller-specific release rules.

## 0.27.231 - Decision cleanup registry

Bridge protocol 42.22-isocompanion-41.

- Register cleanup handlers with their existing early, after-work and after-needs slots.

## 0.27.230 - Decision dispatch adapters

Bridge protocol 42.22-isocompanion-41.

- Dispatch companion decisions through registered controller adapters while retaining the existing arguments, follow trace and drag handling.

## 0.27.229 - Decision kind metadata

Bridge protocol 42.22-isocompanion-41.

- Register companion decision safety tiers and evaluation intervals together, with mode-specific safety rules preserved.

## 0.27.228 - Decision cleanup order

Bridge protocol 42.22-isocompanion-41.

- Extract the three decision cleanup slots and record their cancellation results.
- Verify that work cancellation runs before releasing an active downtime action.

## 0.27.227 - Decision behavior baseline

Bridge protocol 42.22-isocompanion-41.

- Record companion evaluation, selection, dispatch and owned actions in a stock-game decision matrix.
- Replace source-shape assertions for companion decisions with runtime checks.

## 0.27.226 - Retry tables without hidden entries

Bridge protocol 42.22-isocompanion-41.

- Remove gather's only per-type retry entry. The shared 30-second rule for full storage always answered first, so gathering still retries after 30 seconds.
- The job-type matrix now fails when a shared retry rule answers before a per-type retry entry, even when the two delays agree.

## 0.27.225 - Keep the thirty-second sort retry

Bridge protocol 42.22-isocompanion-41.

- Keep the 30-second retry for full sorting destinations. Remove unreachable per-sort entries for the same reasons and verify both floor and container sorting.

## 0.27.224 - Preserve outstanding camp work for its owner

Bridge protocol 42.22-isocompanion-41.

- Keep active camp work and saved recovery data until the responsible module can recover it. Preserve native harvest checkpoints and recognize saved medical visits when their controller is unavailable.

## 0.27.223 - Wait for the exact cargo owner

Bridge protocol 42.22-isocompanion-41.

- Keep active fuel, unloading, upkeep and log-yard receipts attached when their own module is unavailable. Resume recovery through that same owner when it returns.

## 0.27.222 - Free the radio computer when a job pauses

Bridge protocol 42.22-isocompanion-41.

- Pause radio work on direct release and block, cancel only its exact keyboard activity, and preserve the saved radio roll.

## 0.27.221 - Retain borrowed cleaning supplies for retry

Bridge protocol 42.22-isocompanion-41.

- Preserve exact cleaning loans across an ordinary release or block and keep verified cleanup under the cleaning owner.

## 0.27.220 - Pause floor pickup before releasing the job

Bridge protocol 42.22-isocompanion-41.

- Stop the exact floor pickup on direct release, hold its current lease if cancellation is pending, and keep carried cargo for the assigned worker.

## 0.27.219 - Retain exact stock cargo on pause

Bridge protocol 42.22-isocompanion-41.

- Keep an exact carried item or stock batch through ordinary job release and block, so the original worker can retry.

## 0.27.218 - Migrate Maintain jobs to Repair

Bridge protocol 42.22-isocompanion-41.

- Restore and enqueue legacy Maintain jobs as Repair, preserve maintenance target kinds, and keep malformed saved targets from interrupting other job claims.

## 0.27.217 - Migrate Haul jobs to Sort

Bridge protocol 42.22-isocompanion-41.

- Restore and enqueue old Haul jobs as Sort. Preserve saved job IDs, targeted transfers, and existing stock receipts, including a full saved batch.

## 0.27.216 - Fetch job compatibility

Bridge protocol 42.22-isocompanion-41.

- Keep Fetch available to old saves and public callers, including its saved source and destination.

## 0.27.215 - Dressings stay with the medic for retry

Bridge protocol 42.22-isocompanion-41.

- Keep the exact dressing batch when a supply shortage blocks washing. Preserve the review path for ambiguous native receipts.

## 0.27.214 - Stock game order for Lua tests

Bridge protocol 42.22-isocompanion-41.

- Load test modules in the same order as Project Zomboid while preserving fixture setup and intentional reload tests.
- Check for future order regressions. All 419 stock Lua test groups now follow the game order in each load phase.

## 0.27.213 - Shared camp job registry

Bridge protocol 42.22-isocompanion-41.

- Use one camp job registry for ownership, cancellation, retry, scoring, work reach and worker retirement.
- Reuse the same job types for the camp UI, work dialogue and vehicle upkeep. The 3,287-row job matrix matches the baseline after every migration step.

## 0.27.212 - Camp job type inventory and regression matrix

Bridge protocol 42.22-isocompanion-41.

- Catalogue where each camp job starts and which owner handles claim, cancellation, retry and worker retirement.
- Record the existing camp job behavior against stock Kahlua as a baseline for the registry migration.

## 0.27.211 - Safe Lua method lookup names

Bridge protocol 42.22-isocompanion-41.

- Reject non-string method names before checking or caching an object or static method. Keep the existing Lua return conventions.

## 0.27.210 - Camp order rollback reporting

Bridge protocol 42.22-isocompanion-41.

- Keep restoring every squad member after a failed order and flag each incomplete resident restore.
- Report an incomplete camp-duty rollback immediately, stop automatic retries, and direct the player to the camp roster.

## 0.27.209 - Checked holder-death declarations

Bridge protocol 42.22-isocompanion-41.

- The source check now reads each clear position and death-handler order from the Lua source. The custody table labels the two numbers separately, and hand-written order numbers are rejected.
- Each holder-death declaration records a fingerprint of the code it cites. When that code changes, the check fails until someone re-reads the declaration and accepts it again.

## 0.27.208 - Declared custody outcomes on holder death

Bridge protocol 42.22-isocompanion-41.

- Declared the outcome for each custody mark when its holder dies. Eight chore marks clear in the existing order. Other marks follow their owner cleanup or stay with the item.

## 0.27.207 - Unavailable custody owners

Bridge protocol 42.22-isocompanion-41.

- A recognized item claim stays held when its owner cannot answer. A valid owner response can still release or settle the item.

## 0.27.206 - Pending vehicle unload custody

Bridge protocol 42.22-isocompanion-41.

- Pending vehicle unload jobs keep their exact cargo through blocked delivery and save recovery. The worker can still store or return the cargo.

## 0.27.205 - Personal items in raids and extortion

Bridge protocol 42.22-isocompanion-41.

- Raids and extortion respect current personal ownership. Older legacy-only flags no longer reserve items.

## 0.27.204 - Public custody operation exceptions

Bridge protocol 42.22-isocompanion-41.

- Documented the public operation exceptions for work receipts and personal records. Existing callers can continue using these operations.

## 0.27.203 - Overlapping item claims

Bridge protocol 42.22-isocompanion-41.

- An earlier claim allowing an item no longer hides a later active hold. Stale production orders release before the remaining checks run.

## 0.27.202 - Unavailable item data

Bridge protocol 42.22-isocompanion-41.

- Companions hold items when the metadata needed to verify custody is unreadable. Readable, empty metadata remains usable.

## 0.27.201 - Routine item custody protections

Bridge protocol 42.22-isocompanion-41.

- Routine companion item checks protect trade recovery, quest items, another carrier's expedition fuel, and favourites.
- Companions can still equip favourite clothing, use favourite towels for drying and wash favourite dirty dressings. Keepsakes retain their existing read, repair and return allowances.

## 0.27.200 - Owner-registered item custody

Bridge protocol 42.22-isocompanion-41.

- Item custody checks now use claims registered by the systems that own them, with the existing order, results and release behavior verified across 239,064 stock-runtime observations.
- Camp worker retirement reads the eight cleanup marks from their registered owners and clears them in the established order.

## 0.27.199 - Item custody contracts

Bridge protocol 42.22-isocompanion-41.

- Documented which systems protect marked items and added tests for ownership, release, and transfer decisions.

## 0.27.198 - Camp job recovery and compiler headroom

Bridge protocol 42.22-isocompanion-41.

- Organized expired camp jobs and worker retirement around their job types while retaining existing item custody rules.
- Renamed the production expedition module and its route waypoints. Existing expedition saves and the legacy Lua entry points still work.
- Split the cooking, downtime, and EMMA routines to leave more room under Kahlua's compiler limits.

## 0.27.197 - Isolated runtime service failures

Bridge protocol 42.22-isocompanion-41.

- Camp computer and terminal services now handle failures independently. A problem in one service leaves the others running, and the failing service can retry on its own.
- Named the scheduler task settings while keeping their existing cadence.

## 0.27.196 - Shared engine call adapters

Bridge protocol 42.22-isocompanion-41.

- Routed equivalent engine method lookups through the shared call helper. This reduces Lua stack traces when a game object exposes no callable method.

## 0.27.195 - Inventory and sleep hook ownership

Bridge protocol 42.22-isocompanion-41.

- Moved inventory change, transfer, and sleep callbacks to the features that own them. Home Trip retains its inventory hold until custody settles.

## 0.27.194 - Named companion decision priorities

Bridge protocol 42.22-isocompanion-41.

- Named the weights that decide which action companions take and added checks for priority changes.

## 0.27.193 - Save section ownership

Bridge protocol 42.22-isocompanion-41.

- Faulty Field Work data now appears under Field Work in save quarantine diagnostics.
- Unified save section policies while keeping the existing save schema and restore order.

## 0.27.192 - Cancellation and release diagnostics

Bridge protocol 42.22-isocompanion-41.

- Log refused or failed companion cleanup operations with a cooldown. Existing cancellation and retry behavior stays in place.

## 0.27.191 - Companion lifecycle ownership

Bridge protocol 42.22-isocompanion-41.

- Centralized companion retirement and death notifications, keeping cargo and trade settlement ahead of retirement.
- Camp jobs share one rule for retaining claims while a companion is in a vehicle or waiting for restore.

## 0.27.190 - Navigation refactor and compiler headroom

Bridge protocol 42.22-isocompanion-41.

- Split companion route requests into smaller phases.
- Added checks for functions approaching the Kahlua compiler limits.

## 0.27.189 - Project Zomboid 42.23 Stable

Bridge protocol 42.22-isocompanion-41.

- Living Fellows now requires Project Zomboid 42.23.0 Stable. The Workshop and standalone editions use the same exact game build requirement.
- Retired the optimizer combat adapter for the older game builds. Support still reports detected optimizer installations.

## 0.27.188 - Native companion bed entry and sleep

Bridge protocol 42.22-isocompanion-41.

- Companions wait for the game's bed-entry animation to finish before starting sleep. South-facing double beds keep the lane chosen by the native animation and center the sleeping model without shifting the companion onto another tile.
- Bed rest checks that the companion is still asleep in the selected bed before restoring fatigue. Entry failures record the native reason when it is available.

## 0.27.187 - Expedition recovery and Strange Folk outfits

Bridge protocol 42.22-isocompanion-41.

- Expedition drivers remember a confirmed wall or other fixed obstacle even if a character first blocked that spot.
- Older car trips saved during a recovery retry fall back to the marked parking bay if the saved camp entrance cannot be trusted.
- Expedition retries remember recent fixed obstacles and leave room to find detours around new obstructions.
- Evelyn wears her chef hat at the bake sale. Doctor Pest and the Bluegrass Bolt wear their sprayer and aviators, and Clem removes his hat when you claim his gear.

## 0.27.186 - Dwayne's station van

Bridge protocol 42.22-isocompanion-41.

- Dwayne warns the player when they smash a window on his station van. He drives the same van away and resumes the Gospel Hour from his new stop. He also frees his seat when his encounter unloads so he can get back in when you return.

## 0.27.185 - Raid and expedition recovery

Bridge protocol 42.22-isocompanion-41.

- Bandit raiders approach distant marked supplies in shorter outdoor legs. Raid logs record blocked approaches and the reason the party withdrew.
- Car expeditions retain the camp road entry and confirmed fixed obstructions across outbound recovery. A stale pedestrian exclusion can be rechecked when it prevents planning around a later obstacle.

## 0.27.184 - Project Zomboid 42.23 Stable

- Support the final Project Zomboid 42.23 Stable build alongside 42.22.2 and 42.23.0-RC1. Bridge protocol 42.22-isocompanion-41 and save schema are retained.

## 0.27.183 - Project Zomboid compatibility

- Keep exact Project Zomboid runtime checks aligned across the bridge, installer and test runner. Bridge protocol 42.22-isocompanion-41 is unchanged.
- Bug reports can include the exact pre-release build and game revision, including when Living Fellows cannot start on that build.
- Keep Zomboid’s own world-map close action intact so it can save map settings while Living Fellows finishes the expedition picker.

## 0.27.181 - Traveling traders

- Hester Womack brings food and water, Errol Blevins trades hunting supplies, and Dovie Platt brings first aid. Clovis Peake carries handguns and matching ammunition and can turn up on foot along the roadside.
- Companions who see a trader can tell you they have arrived and exchange a few words. Right-click a trader and choose **Trade** to review their goods and select what to barter.
- Drivers park outside camp, pocket their own keys and lock their cars. Visits, purchases and exact trader belongings persist across saves.
- Belt radios open a shared **Radio Orders** panel for expeditions, Send Home, Base Watch, Camp Pickup and Markus. Expedition calls identify the speaker and give companions a beat before answering.
- Save named expedition presets and remember the panel layout across saves.
- Returning Send Home crews put reachable cargo into marked camp storage and keep custody across an interrupted unload or reload.
- Incorporates Project Zomboid 42.23.0-RC1 compatibility while retaining 42.22.2 support and bridge protocol 42.22-isocompanion-41.

## 0.27.180 - Raid fixes

- A bandit scout or raider that you or a companion hit now fights back against whoever hit it, for a few seconds after each blow. Before, scouts and raiders took the beating without answering. One that is badly hurt runs for home instead, and a badly hurt raider calls the whole raid off.
- Hitting a raider at your camp still turns only that raider against you, not the rest of its camp.
- A raider already carrying supplies taken from a household no longer holds the night's raid open for two game hours after getting home. Only what was taken from your camp that night keeps the raiders together.
- A raider can unload supplies from your camp even when older tribute in the same pack is too large for the stash.
- The line raiders say on the way in is now spoken only while they are still outside your camp, not once they are at the fence.
- Project Zomboid 42.22.2 and bridge protocol `42.22-isocompanion-41`.

## 0.27.179 - Bandits come to camp

- Bandit camps nearby can send a daylight scout. Companions call out the direction if the scout is spotted.
- After scouting, bandits may visit at night while you are near camp. They go after marked Food and Medical supplies and bring whatever they carry home.
- Visible hostile people now count toward the camp alarm. One can make the camp stand to, and three can trigger fall back.
- Project Zomboid 42.22.2 and bridge protocol `42.22-isocompanion-41`.

## 0.27.178 - Extortion fixes

- A household that bandits squeeze can now recover from a supply collapse once it has its supplies back. Its supply level shows what it really has, and a worse shortage, such as water, keeps its own name. What the bandits take is named as the shortage only when nothing is worse.
- When a household marks a bandit camp on your map for "Deal with the camp", the camp stays at least a week from then, as it does after a tip-off.
- A household asks you to deal with the camp only after the bandits have come for its supplies at least once.
- A household's thanks after the camp falls no longer invite you to collect a reward you have already chosen or turned down.
- Collectors still walking home four game hours after a collection go back to ordinary camp life, so one stuck collector can't stop the camp's later visits.
- A household's warning about the bandits waits until someone close to you can actually say it.
- Project Zomboid 42.22.2 and bridge protocol `42.22-isocompanion-41`.

## 0.27.177 - Bandits and households

- Nearby bandit camps demand supplies from households every three game days. When you're near enough to witness it, two collectors walk to the house. Away from you, the household falls short and restocks more slowly.
- Paranoid or Militarized households with enough fighters may refuse. Both groups fight only for the duration of that collection.
- An extorted household can ask you to deal with the bandit camp. The leader marks it on your map. Help end the threat for a choice of real supplies and better standing.
- Project Zomboid 42.22.2 and bridge protocol `42.22-isocompanion-41`.

## 0.27.176 - Household fixes

- When the last resident of a house walks out sick, the house's job closes without blame and its map marker goes, as when a household moves away.
- A household with no water nearby and no house to point you to now says it has no lead. It no longer asks for another minute each time you ask.
- Households that have moved away for good no longer use up room in the save, so new households, camps and Strange Folk keep arriving in long games.
- The household limit setting now gives its range in meters.
- A household that came to your camp for shelter no longer waits there forever. Anyone you have not asked to join says goodbye after three days and walks off, which frees their place under the companion limit. Their card in the talk panel says how long they will stay and offers Send away, so you can ask them to go sooner.
- If a household's trade cupboard or crate is picked up or broken, they choose another container in the house and keep restocking from where they left off.
- Taking supplies a household has just put on its shelf while you had it open now counts as theft, like taking anything else there.
- Project Zomboid 42.22.2 and bridge protocol `42.22-isocompanion-41`.

## 0.27.175 - Households worth visiting

- Households keep supplies in a real cupboard, crate or shelf and replenish them when the house loads. What they stock reflects their personality. You can barter for goods beyond their reserves.
- Household rumours point to real neighbours, stocked houses, water or a recorded horde. New map notes show when you heard the rumour and how far away it was.
- Serious untreated illness can put a resident to bed. They may leave if nobody helps. Households that run out of supplies can abandon their homes or ask for shelter at your camp.
- The household spawn setting applies within 300 tiles of you or your nearby camp. Up to 12 households can live across the map.
- Project Zomboid 42.22.2 and bridge protocol `42.22-isocompanion-41`.

## 0.27.174 - Bandit toll fixes

- Picking a paid toll back up before the bandits collect it now counts as refusing. A floor the game has not loaded never counts against you.
- If you are already running when bandits first see you, you get two seconds to stop. Running after that is still a refusal.
- Fighting zombies pauses the challenge and the toll clock, so the fight does not use up your time to decide.
- Only the bandit you hit says it hurt. If that bandit is down, the leader calls the fight.
- A camp marked by a household tip-off stays for seven days after the tip. If it leaves before you visit, its map note goes too.
- Camps never keep their supplies in a stove, fridge, bin or other appliance. Older camps pick the best storage in the house.
- Bandits name the toll in plain words, such as "the chips and the water bottle". The menu still shows the counts.
- Project Zomboid 42.22.2 and bridge protocol `42.22-isocompanion-41`.

## 0.27.173 - Stand and deliver

- Bandits can stop you and name a toll from what you carry. Calmly back away during the first challenge, pay the demand, or refuse and fight. Your companions hold fire while you decide.
- The world menu names the exact items. Payment leaves them on the ground. A bandit waits for you to back away, then collects them for the camp stash.
- Injured or outnumbered bandits may run for cover. A last bandit who surrenders can be let go or taken prisoner. Prisoners can be invited after twelve game hours and start to leave after two days.
- Camps keep their supplies in a real container. Added new bandit and companion dialogue with clean variants.
- Project Zomboid 42.22.2 and bridge protocol `42.22-isocompanion-41`.


## 0.27.172 - Bandit camps and household tip-offs

- Bandits guard and patrol their camps. Patrollers skip blocked routes, and old camp barricade orders are retired when the save loads.
- Strange Folk keep their own house but leave nearby buildings available. Ordinary groups use separate spacing for households and camps. Near your base, the search starts from camp.
- New games have a 10% daily bandit-camp chance. Existing saves keep their current sandbox setting.
- An undiscovered camp can disperse seven game days after it forms, once its people are off the map. The existing interval between camps still applies.
- Households can mark the rough location of a nearby bandit camp. Hearing about it leaves discovery for when you visit. Bandits have new challenge, patrol and investigation lines.
- Project Zomboid 42.22.2 and bridge protocol `42.22-isocompanion-41`.

## 0.27.171 - Automatic ladder routing

- Followers can use a verified ladder their leader crossed and take turns climbing. Move orders, camp work and walking expeditions can use nearby ladder links to reach another floor.
- Companions check the landing and keep the exact gear they carry. A companion who has to withdraw can climb a known ladder to escape.
- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-41`.

## 0.27.170 - Forage and camp crafting fixes

- Forage expeditions leave only between 06:00 and 18:00, and not in heavy rain. A night, late or rainy start used to walk the crew out to the woods only to turn straight back. The planner now says why and when to send them.
- Time spent waiting out zombies at a forage site no longer counts against the crew's working time.
- A forage crew that runs out of carrying room now says so, instead of reporting that nothing else was worth picking.
- A medic with painkillers or antibiotics already in hand gives those before applying a poultice.
- Hauling into Tools, General, Crafting or Weapons storage no longer restarts the camp's stock checks each time. The Base page's twine and poultice counts refresh within ten seconds.
- A medic's line after making a poultice no longer says it went to the first aid supplies when it was stored in General.
- New tests cover the camp craft worker from plan to put-away, a guard keeping a carved spear, the medic's choice between wounds, medicine and poultices, forage picking, carrying limits, empty sites, dusk and zombie holds, a forage trip's cold restore, and never stowing finds in a locked trunk.
- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-41`.

## 0.27.169 - Forage expeditions

- Send a squad on foot or by car to forage in woodland away from camp. Choose food, medicinal plants, crafting materials, or anything useful.
- Crew members pick from the game's actual forage spots and return their finds to marked storage. Drivers can bring the finds back in the trunk.
- The return report lists the finds by item and counts recognized poison left behind. The crew records the site on the map.
- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-41`.

## 0.27.168 - Camp crafting and medicinal poultices

- Camp companions craft twine, rope, splints and spears when supplies and camp demand allow.
- Camp medics can make medicinal poultices and apply them to eligible wounds using the native treatment actions.
- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-41`.

## 0.27.167 - Fixes for mending, fishing nets, and workouts

- A companion carrying a pulled or broken fishing net no longer stands idle for good when no Tools or General storage has room. After 30 seconds without a shelf, or 3 minutes in all, they keep the net and go back to work, and the Angler can set it again.
- Nets whose carrier died, left camp or went off duty no longer count toward the camp's two nets.
- Companions find sewing supplies in well-stocked camps. The search used to start over every 30 seconds and never finished past about 300 stored items.
- A borrowed needle, thread or workout weight no longer stays locked when its shelf is unmarked, the camp is abandoned or the borrower dies. The borrower keeps supplies whose shelf is gone, and a stale loan on any other item is dropped.
- A companion's saved soreness and exercise habit survive a game update.
- Tests now cover a patch that leaves the hole open or spends no thread, the two-net limit, items that are not net catches, and malformed fitness saves.
- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-41`.

## 0.27.166 - Mending, fishing nets, and workouts

- Companions mend holes in their own clothes during downtime using stock sewing actions and earn Tailoring XP.
- Camp Anglers can set and check up to two nets in marked Fishing areas and deliver their catches to camp storage.
- Companion workouts now use stock repetitions with experience, endurance loss, and delayed stiffness.
- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-41`.

## 0.27.165 - Camp firefighting fixes

- Camp residents no longer hold back from a fire while a downed, hurt or busy companion lies or stands nearer to it. A nearer companion who can help still gets the first chance, for 3 seconds at most.
- Cooking spot messages give distances in meters, and the all-clear after a camp fire no longer mentions a next room.
- Living Fellows shuts down cleanly on game versions that lack the new-fire event.
- Tests now cover leaving pyres alone, extinguishing without a spent dose and the Chef's night rule.

- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-41`.

## 0.27.164 - Chef fires and camp firefighting

- Chefs use outdoor cookers when the camp stove loses power. Mark a spot with Cook here, or let the Chef find a cooker or build a campfire on safe ground.
- Camp residents respond to accidental fires with stock extinguishing supplies. They can respond after curfew when the route is safe and let working cookers and active pyres burn.
- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-41`.

## 0.27.163 - Human combat test for timed weapon draws

- No gameplay change. The full release test again checks that a companion with an empty gun switches to a carried melee weapon when fighting a hostile survivor. It now expects the timed draw from 0.27.162 and keeps the old weapon in hand until the draw completes.

- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-41`.

## 0.27.162 - Vehicle entry and weapon swaps

- Companions play seat animations when getting into and out of vehicles. Drivers wait for everyone to finish, and emergency exits stay immediate.
- Companions draw from a belt or back slot faster than from a bag. They draw as a threat approaches and keep a working weapon in hand once a zombie is within reach. If the weapon breaks or runs dry, they make room before switching.
- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-41`.

## 0.27.161 - Native treatment and skill books

- Companions use the game's timed actions to stitch wounds, disinfect them, remove bullets and glass, and clean burns. The game applies the treatment and the medic retains ownership of the patient's care.
- Companions read skill books with the game's page timing and XP multipliers. A new sitting or save reload resumes from the same reader's page.

- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-41`.

## 0.27.160 - Native first aid

- Companions use the game's bandage and splint actions, including when treating themselves or another survivor. A medic treating the player shows progress in the health panel.
- Replacing a dirty dressing removes it first, then uses the reserved clean one. Normal treatment timing, supplies and First Aid XP follow the game.
- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-41`.

## 0.27.159 - Gravekeeper belongings recovery

- Gravekeepers recover when the exact item from an unfinished floor drop moved or was taken. They can finish sorting the remaining belongings and continue the pyre order.

- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-41`.

## 0.27.158 - Review fixes for 0.27.155-0.27.157

- A companion asleep in a bed no longer stays visibly off the mattress all night when a second animation keeps playing. The body is lined up within 15 seconds at most.
- A Gravekeeper checking for a marked floor for corpse belongings now stops at the first usable tile. Large sorting floors no longer cost a full scan on every search step.

- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-41`.

## 0.27.157 - Companion drinking habits

- A few companions share a drink at camp, go looking when their own stock runs low, or decline and stay for the company.
- Drinks use real portions and the game's intoxication. Intoxicated companions cannot drive camp pickups or expeditions.

- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-41`.

## 0.27.156 - Companion smoke breaks

- Smokers can take short outdoor breaks at camp and after a serious fight. Some companions can join, comment, or decline.
- Companions use real cigarettes, packs, matches, and lighters from their own inventory or eligible nearby marked storage. Camp work keeps the last shared light.
- Orders, threats, and urgent work interrupt the break. The game handles lighting, smoking, and nicotine effects.
- Companions already standing on their Stay tile can settle into downtime instead of repeatedly trying to return to it.

- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-41`.

## 0.27.155 - Camp logistics movement

- Companions finish an active walk to marked storage before switching to another routine camp job. Emergencies, urgent animal care, and duties that need settling can still interrupt the trip.
- Cleaners keep their turn while waiting briefly to start a prepared job, preventing repeated switches between cleaning and hauling.
- Storage approaches wait for a route before stepping. A companion gets time to make progress after a search, and steering off an old route starts a new search instead of reporting a blockage.
- Camp workers retry an interrupted storage animation once when they still have the same job, item, and marked container.
- Bed exits log the reason and whether the companion was entering the bed or already asleep.

- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-41`.

## 0.27.154 - New forage ground and blocked car doors

- A Forager waiting for the ground to grow back looks again as soon as you mark a new camp area, and finds forage ground in its reach right away instead of up to ten minutes later.
- A companion whose hotwire order ends at a blocked car door keeps their camp job and any borrowed camp item while they keep trying to get out, for up to a minute after the attempt.

- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-41`.

## 0.27.153 - Camp Forager fixes

- Foragers give way when the player has already queued a pickup for the same spot.
- Foragers return finds carried in their own packs, try other suitable shelves when storage is blocked, and put away the rest of the bag when one find has nowhere to go.
- Changing a camp boundary retires picks that are no longer in reach. Foragers can finish putting their finds away after dark before taking shelter. The suggested Forager is available for outdoor work.

- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-41`.

## 0.27.152 - Camp Foragers

- New camp role: Forager. In daylight a Forager walks the forage ground within the camp's work reach, picks the same spots your own search finds and brings the finds home by shelf: wild food to Fresh or Regular food, medicinal plants to Medical, dogbane, twigs and stones to Crafting, seeds to Farming supplies, a log to Construction, and anything without a marked shelf to General.
- Finds come out of the same stock as yours, so a Forager near camp leaves less for your own search. A spot a companion picks also disappears from your search view.
- What a Forager can find follows the game: Foraging skill, season and weather decide, and medicinal plants need the Herbalist recipe. Park Ranger companions know it from their trade, as a Park Ranger player does; anyone else can learn it from the Herbalist magazine. The companion's Character page now shows whether they know it. Picks earn the game's own Foraging XP.
- Below Foraging 5 a poisoned berry or mushroom comes home unmarked, exactly as it would for you. From Foraging 5 the Forager throws it away and says so.
- Foragers stop at 8 in the evening and put the day's finds away before the camp's night rule begins at 9. They stay home at night and in rain heavier than a drizzle, rest when worn out, leave town trash and junk alone, and carry the finds home once the bag holds 8 kg. With nothing left nearby they wait for the ground to grow back. The companion's Orders tab shows what the Forager is doing and suggests a Park Ranger or a companion with Foraging 3 or more for the job.

- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-41`.

## 0.27.151 - Rope climbers enter a crowded window

- A companion climbing a sheet rope no longer hangs at the top when someone is standing just inside the window, such as the companion who climbed first or you. They climb in beside them, as you can.

- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-41`.

## 0.27.150 - Car key spotting

- Companions with you point out car keys they see on the ground within about six metres, naming the car the keys fit and which way it is parked. Keys on a dropped key ring count too.
- Each key is mentioned once per save. Companions stay quiet about keys at camp, keys you already carry a copy of, keys behind a wall, and while zombies are about.
- One companion looks around per second over a small area, so the search costs the same with any party size.

- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-41`.

## 0.27.149 - Companion hotwire orders

- A companion can take a hotwire order when a marked camp container is unavailable. They keep any outstanding camp supplies or cargo for the normal return process.

- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-41`.

## 0.27.148 - Handover startup safeguard

- Handover stays idle when the Java bridge is unavailable. Saved transfers are kept for the next launch with a working bridge, and the startup diagnostic remains visible without repeated Handover errors.

- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-41`.

## 0.27.147 - Companion climbing safety

- Companions stow heavy hand items before using a sheet rope. Bags and their contents stay with the companion, and light equipment can stay in hand.
- A companion using a sheet rope can finish through a clear upper window and regain control once standing on solid ground.
- Saves made during a native vertical climb use the companion's last verified departure tile until the companion is standing on solid ground again.
- Cancelling a queued native climb clears the pending start. Companions wait for solid footing before taking on voluntary movement or combat.
- Project Zomboid 42.22.2 and native bridge protocol 42.22-isocompanion-41.

## 0.27.146 - Morton and Buster

- Morton and Buster can talk when other nearby companions cannot form a conversation. Eligible camp pairs still get their reserved chance to share deeper background stories.
- Morton can find Buster in large inventories and nested bags. Older saves still require a single doll named Buster before assigning its permanent identity.
- A newly met Morton can start his show and offer the first visit. A newly spawned puppet keeps its name after saving and reopening.
- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-40`.

## 0.27.145 - Strange Folk voice fixes

- Strange Folk camp conversations no longer crowd out the deeper background stories that companions share after long acquaintance.
- Each recruit's own camp conversation waits a day before it comes up again, and every reply now has two possible follow-ups.
- The Journal shows a recruited Strange Folk's own trade, manner and the past they have told you, instead of the rolled profession that contradicted them. Their skills are unchanged.
- Morton from saves begun before 0.27.144 recognizes the puppet he still carries, so Buster talks again.
- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-40`.

## 0.27.144 - Strange Folk memories and farewells

- Strange Folk can remember when they joined, with wording specific to the recruit and a place when one was recorded.
- All 41 profiles have their own final words and memorial lines. Camp companions grieve first and share warmer memories from the seventh day.
- Older saves retain the encounter details they had already recorded for recruited Strange Folk.
- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-40`.

## 0.27.143 - Strange Folk camp scenes

- Recruited Strange Folk can start their own camp conversations. Certain pairs have exchanges of their own, and Morton and Buster take separate turns.
- These conversations use the existing camp speech schedule and stop when interrupted.
- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-40`.

## 0.27.142 - Strange Folk voice roster

- The remaining Strange Folk who can join have their own recruitment lines, Talk answers, background stories, and camp and travel banter.
- Darla Jo Simms and Kenny Hoskins have distinct voices. An older Sleeper recruit can recover the correct profile from the original encounter.
- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-40`.

## 0.27.141 - Strange Folk voices

- Clem, Hollis, Hatcher, Milli, Morton and Buster, Doctor Pest, and the Bluegrass Bolt keep their own voices after joining.
- The pilot adds personal Talk answers, trust-gated stories, and camp and travel remarks at the existing speech cadence. Older saves can recover known recruit identities.
- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-40`.

## 0.27.140 - Camp Follow orders

- A blocked dressing wash can hand off to Follow while preserving the original supplies and unresolved receipt for review.
- Orders show when Follow is still waiting for camp work. The selector changes once the order takes effect, and you can retry a failed hand-back.
- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-40`.

## 0.27.137 - Expedition Notes

- Expedition reports mark the places your crew actually worked or checked on the world map. A building search uses X for verified coverage and a slash for partial coverage.
- Open a dated report, keep your own comment, and use the planner to revisit the site.
- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-40`.

## 0.27.136 - Launcher and camp UI

- The collapsed LF launcher uses roughly half the space, with the label and open arrow on one row.
- Camp pickup leaves room for warnings and details that wrap onto multiple lines.
- The Gravekeeper role explains which areas it uses, and body collection shows its destination in Production.
- Floor sorters pick up items from reachable neighboring tiles. They release interrupted loot actions before walking and recheck reach before transferring the item.
- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-40`.

## 0.27.135 - Expedition return saves and Follow diagnostics

- Expedition returns take priority over ordinary autosaves. The checkpoint refreshes changed floor-sorting inventories together and keeps their item ownership checks.
- Optional slow Follow tracing records the companion and where time was spent in the update.
- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-40`.

## 0.27.134 - Scavenging and carry limits

- Companions skip redundant tools while scavenging and replace carried loot only for a genuine equipment improvement or a needed supply.
- Ordinary field scavenging stops bringing in extras at the soft carry limit. Companions leave eligible surplus on the ground only when they exceed the hard carry limit or make a useful exchange.
- Actual field drops identify both items, the reason and the load before and after in the game log.
- Right-click Wear on keeps your clothing or bag choice even if the companion already started its own wear animation.
- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-40`.

## 0.27.133 - Expedition setup and scavenging animations

- Expeditions require an established camp. The Expeditions tab shows how to set one up, and expedition shortcuts check the same requirement.
- Companions face the container before starting the search animation.
- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-40`.

## 0.27.132 - Expedition planner reliability

- Road expedition review and launch can finish while the selected leader is moving. The planner checks that the leader can reach the route from their current position.
- Pausing the game preserves pending expedition reviews and launches. Preparation still times out after 12 seconds of active gameplay.
- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-40`.

## 0.27.131 - Camp storage identity

- Newly marked camp storage gets a distinct persistent identity when older crates remain on the same square. The Wood crew can find and borrow its axe from the correct Tools crate.
- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-40`.

## 0.27.130 - Smoother vehicle braking

- Companion drivers approach bends with steadier speed targets, reducing repeated brake light flashes and brake sounds.
- Routine braking uses separate apply and release thresholds and briefly coasts between taps. Urgent stops can still brake immediately.
- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-40`.

## 0.27.129 - Expedition and encounter driving

- Car expeditions aim for 40 km/h on open roads.
- Len and Della use full throttle on the final scripted approach in their roadside encounters.
- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-40`.

## 0.27.128 - Smoother expedition transitions

- Expedition launch reuses matching road calculations and prepares new routes across frames. Cancel preparation from the planner before the crew leaves.
- Remote camp returns reuse the saved crew snapshots and separate the save and view teardown across frames.
- The expedition view waits for the game’s lighting worker across frames when opening from the planner and when returning to the player.
- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-40`.

## 0.27.127 - Expedition route recovery

- Companions retain Follow and Regroup routes through interruptions in game updates.
- Small formation shifts reuse the current route when its remaining steps are still valid.
- Tall-wall climbs started by stock pathfinding use the same vanilla success and failure checks as an explicit companion climb. Active climbs use the animation timeout so a slow start can finish.
- Expedition crews retry temporary passenger-door lock failures within the boarding window.
- A boarding safety hold releases only the current expedition's own approach to the assigned seat.
- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-40`.

## 0.27.126 - Stable expedition hotfix

- Car expeditions keep their boarding time when the game pauses or stops updating. Companions still time out if boarding stalls during play.
- Walking fallback keeps the reason the car trip stopped after the vehicle save completes.
- Expedition regrouping preserves route recovery when a companion gets stuck on the way home.
- Project Zomboid 42.22.2 and native bridge protocol `42.22-isocompanion-40`.

## 0.27.125 - Fishing expedition return

- Fishing squads walk back to the parked car before the boarding timer begins.
- If boarding fails, the squad releases its boarding action and seat reservation before walking home.
- Native bridge protocol `42.22-isocompanion-40`.

## 0.27.124 - Expedition planner polish

- Choose the task, squad and travel before selecting a destination. Click a valid destination on the map to bring it back to the planner.
- Review the plan before sending any squad, including trap-line trips. Route problems explain what to fix before the squad can leave.
- Clearer trip, travel and return labels.
- Native bridge protocol `42.22-isocompanion-40`.

## 0.27.123 - Trap lines by car

- Set and check forest trap lines by car. Companions park by the forest, work the traps on foot, and drive back to camp with their supplies and catches.
- Native bridge protocol `42.22-isocompanion-40`.

## 0.27.122 - Recipe search after reload

- The daily recipe search now rotates by world day. After a load or respawn, companions continue through the marked shelves and deeper titles instead of starting again at the top.
- The trap-line retry button reads "Retry unloading" instead of "Retry wood delivery", and the retry notice no longer says wood.
- Native bridge protocol `42.22-isocompanion-40`.

## 0.27.121 - Trapper review fixes

- Daily recipe searches wait for reading light and rotate through marked shelves and deeper item slices. Craft planning combines exact inputs across bounded passes.
- Camp Trappers can keep checking traps while a craft delivery waits for storage. Loans can return from a carried bag or to a compatible shelf when the original marking is removed.
- Tightened ownership, action cancellation, and save checks for trap catches and learned recipes.
- Fixed expedition recall, marked-camp handoff, and trap-line status when a trip is blocked or carrying its full setup load.
- Native bridge protocol `42.22-isocompanion-40`.

## 0.27.120 - Remote trap lines

- In Expeditions, choose Set trap line and send a team to an unloaded forest with camp traps and bait. The team returns to camp after placing the line.
- Check trap line sends a later team back to those same traps to collect catches and re-bait. The camp remembers exact sites across saves.
- Catches use stock trapping rules while the forest is unloaded, including after a save and reload. Teams bring catches to camp food storage and return unused supplies.
- Trappers process raccoon catches through the same stock animal actions used for rabbits.
- Native bridge protocol `42.22-isocompanion-40`.

## 0.27.119 - Camp recipe learning and trap crafting

- Companions occasionally read recipe magazines from their own inventory or camp reading shelves. Trappers look for unknown trap recipes first.
- Trappers restock the camp with native recipes they know and meet the skill requirements for. They borrow exact tools and materials from camp storage, then return finished traps to Tools and repay unused supplies.
- Learned recipes stay with the companion across saves.
- Native bridge protocol `42.22-isocompanion-40`.

## 0.27.118 - Camp Trapper

- Assign a Trapper in Orders. They choose nearby sites, set traps from Tools storage and use spare bait from camp food storage.
- Traps use the game's own catch rules. Leave the area so it unloads, then return to let the Trapper collect their catch and take it to the kitchen.
- The player or companion who collects a catch from a camp trap earns Trapping XP. Live rabbits are killed and butchered through stock actions, and companion saves retain the exact animal while it is being carried.
- Native bridge protocol `42.22-isocompanion-40`.

## 0.27.117 - Strange Folk introductions and equipment

- Selected encounters clear nearby incidental zombies before the first survivor spawns. This gives drivers room to board and vulnerable residents time to start their scenes.
- High starting population and sprinters each extend that clearance by two tiles. Visible zombies, active threats and encounter-created zombies stay in play.
- Roadside encounters start with a working engine in their authored cars.
- Corrected Martha Voss's and Della Baines's outfits, fixed empty or incorrectly loaded firearms, and supplied loose rounds where survivors need to reload during combat.
- Native bridge protocol `42.22-isocompanion-40`.

## 0.27.116 - Three roadside encounters

- Three drivers brake for you in locked cars. Dean drives on, Len hits a streetlight and collapses after getting out, and Della's wreck catches fire while she's still inside.
- Each driver has distinct dialogue and a different set of supplies.
- Native bridge protocol `42.22-isocompanion-40`.

## 0.27.115 - Otto Bryant's story

- Talk to Otto through the fence about how he got trapped, his county work and the machete he brought. He reacts as the opening clears and has more to say after he gets out.
- Otto has a machete in hand and carries a water bottle, a bandage, a flashlight and a spare battery.
- Native bridge protocol `42.22-isocompanion-39`.

## 0.27.114 - The survivor behind the fence

- Otto Bryant is trapped inside a small metal enclosure with three of the dead at the gate. The fence holds against them. Dismantle the gate or a fence panel to give him a way out, and clear his exit so he can make it through.
- Native bridge protocol `42.22-isocompanion-39`.

## 0.27.113 - Camp work, carried supplies and succession recovery

- Follow releases a companion's unfinished log-stacking assignment even when the order comes immediately after loading a save. Another companion can then take over, and any log bundle already made stays accounted for.
- Companions can leave camp work for an expedition when their borrowed rope's original shelf is full or unloaded. They keep the exact rope to return as camp stock.
- If you reload after the Base Watch leader dies, another eligible resident can take over. The watch ends if nobody can take over.
- Abandoning a camp clears its outstanding fuel deliveries and borrowed-can claims. The cans and their contents stay where they are.
- Companions continue looking through large inventories and nested bags for food and drinking water across updates.
- Taking over a companion retries a failed player save or an interrupted recovery after reload, using the same successor.
- Native bridge protocol `42.22-isocompanion-39`.

## 0.27.112 - Smoother medic approaches and shelving

- A companion walking over to treat someone who is still moving keeps its route while the patient stays within about 1.5 tiles of it. It used to stop and start a new route every time the patient stepped onto another tile, which made the walk choppy.
- A companion that reaches the tile beside a patient but stops just short of reach now steps the last bit and starts treating. It used to stand there re-planning the same walk several times a second, sometimes for half a minute, until the treatment gave up.
- A medic waits for the zombies around it to ease off before walking over to treat someone. During a fight it used to start that walk and have it cancelled again by the danger check on every decision, so it stood in place twitching.
- A companion putting items away no longer stands still for up to a minute and a half while its route to the shelves is checked. After 3 seconds it walks to the nearest shelf with the game's own pathfinder. A shelf it cannot reach still fails and is retried later.
- Native bridge protocol `42.22-isocompanion-39`.

## 0.27.111 - Quieter danger checks

- A companion's quick danger check runs every 400 ms instead of every 100 ms while a complete scan finds no zombie within 24 tiles on its floor and nothing has been seen, heard or reported on the stairs. Even a sprinting zombie needs several seconds to cover that distance. Any zombie in range brings back the 100 ms check.
- Native bridge protocol `42.22-isocompanion-39`.

## 0.27.110 - Quieter camp decisions

- A companion reading, resting or working in place at camp or at its post makes a full decision every 400 ms instead of every 100 ms. Its senses still check for danger every 100 ms. A threat, a sound, the player in danger, a new order or a route brings back the full decision at once.
- A companion's inventory check during decisions is reused for up to 5 seconds while the inventory is unchanged, instead of being rebuilt every half second. Item transfers and known inventory changes still refresh it at once.
- Native bridge protocol `42.22-isocompanion-39`.

## 0.27.109 - Expeditions finish at camp

- A crew returning to a marked camp finishes there even while you are away. When camp loads, the same crew returns to its saved positions. An old Follow order can no longer pull a returned companion across town.
- Camp deliveries and borrowed-tool returns still take place when it is safe. With restocking off, the crew waits at camp for new orders. With restocking on, it restocks and resumes base duty after delivery.
- Expedition review shows where the crew will return. The debrief distinguishes arriving at camp from putting supplies away and keeps track of cars left behind.
- Native bridge protocol `42.22-isocompanion-39`.

## 0.27.108 - Companions learn from their work

- Companions gain skill XP from fighting and working, at the game's normal rates. The game credited most of this XP only to the local player and silently dropped a companion's. An axe fight gave no Axe, Strength, Fitness or Maintenance XP. Shooting, reloading, farming, animal care, fishing and removing stitches gave none either, and sheep shearing never kept its XP, despite the 0.27.9 note. Crafting, building, barricading, surgery and TV already counted and are unchanged.
- Sandbox XP multipliers, traits, professions and skill books apply to companions as they do to the player. A companion's level-ups show no text and play no sound.
- Companions keep their skill-book progress through a save and reload. Before, every reload cleared it.
- New companions start each skill with the XP its level needs, as a new player does. Their starting levels had no XP behind them, so a companion had to earn a skill's whole total again before its next level, and the first reload reset what it had earned.
- Camp crops are shared for Farming XP. Whoever harvests one earns the game's normal harvest XP once, whoever planted it. The game pays only the planter, so companions earned nothing for the player's crops, and the player nothing for crops companions sowed.
- The Support report says whether companion skill training is available. If a game update changes the XP system, companions still spawn and train as they did before this release, and Support gives the reason.
- Native bridge protocol `42.22-isocompanion-39`.

## 0.27.107 - Follow after log-stacking duty

- Companions can leave log-stacking duty when their original rope shelf is full or unloaded. They keep the exact borrowed rope as camp stock for later return.

- Unfinished log-stacking work can release its worker while the yard is unloaded. A bundle already being reconciled keeps its recovery receipt.
- Native bridge protocol `42.22-isocompanion-38`.

## 0.27.106 - Stricter ownership and resumable native probes

- Repair and forced uninstall accept a generation with damaged mod metadata only when most of its Living Fellows code still matches its install receipt. One unchanged file left in a different mod is no longer enough.
- Install and uninstall leave a mod whose ID differs from Living Fellows only by case, such as `survivorcompanion`, in the mod list. Build 42 treats it as a different mod.
- The native controls probes that continue a save (`saveverify`, `knowledge`, `radiodevices`, `followersitting`) refuse to run unless `savesetup` prepared it for the same historical run, and refuse `-SeedSave`. Reseeding scenarios no longer replace the save they continue.
- Native probes resolve a relative `-HistoricalRunRoot` from the current PowerShell folder, drop a quoted installed bridge agent from the launcher, and keep only the two newest earlier runs of each probe under `build\native-probes`.
- Native bridge protocol `42.22-isocompanion-38`.

## 0.27.105 - Installer ownership and diagnostic fixtures

- Repair and forced uninstall verify original Living Fellows files when mod metadata is damaged. Conflicting Living Fellows IDs are rejected in both metadata files.
- Standalone installation validates the mod ID in both copies of mod.info before changing the launcher or installed mod.
- Live sandbox preparation removes the exact legacy ID, including escaped entries, while retaining similarly named mods.
- Native diagnostics stage the current payload with the older save in an isolated cache. The historical combat evidence collector reads the paths and log prefixes from those runs.
- Native bridge protocol `42.22-isocompanion-38`.

## 0.27.104 - Installer repair after the rename

- Install.bat can again repair a Living Fellows install whose `mod.info` is missing or edited, and `Uninstall.bat -Force` can again remove one. Since 0.27.102 both stopped at the damaged file. A `mod.info` that names the other Living Fellows ID is still refused.
- Live sandbox tests no longer link or enable a leftover `SurvivorCompanion` install beside the copy under test, which loaded old and new code together.
- The native probe scripts under `artifacts/` use the Living Fellows names again. They failed after the rename, and the combat evidence collector returned nothing.
- Companion combat checks "nothing close, attacking or attacking the player" in one place instead of four, and medical body facts read the bridge protocol from the mod's identity. Nothing a player sees changes.
- Native bridge protocol `42.22-isocompanion-38`.

## 0.27.103 - Camp conversation and stair steering

- Companions can answer Talk from their chairs when the player is close and has a clear line of conversation.
- NumPad 3 steering can carry a companion over the top step onto the landing. The overhead name follows their height on the staircase.
- Expand routine banter from 46 to 185 lines and share recent-line history across companions.
- Native bridge protocol 42.22-isocompanion-38.

## 0.27.102 - Living Fellows identity

- Use Living Fellows in the mod list and ZombieBuddy approval. The mod ID is `LivingFellows` and the native bridge is `LivingFellowsBridge.jar`.
- For an existing save, select Living Fellows in its mod list before playing. The standalone installer migrates the default profile, and saved companion data stays attached to the world.
- Native bridge protocol `42.22-isocompanion-38`.

## 0.27.101 - Mixed-threat compatibility

- Let companions respond to an urgent, visible A-Life or Bandits2 hostile when the only zombies in sight are distant. Close or immediate zombie danger still takes priority.
- Use a version-neutral A-Life Interop profile in support data.
- Native bridge protocol `42.22-isocompanion-37`.

## 0.27.100 - Workshop compatibility refresh

- Validate the official signed-game PZ_Optimization agent and both action evaluation routes before enabling the existing companion-targeted combat adapter. Support identifies the verified optimizer build or explains why the adapter is unavailable.
- Report the A-Life Interop interface version in Support and record the Workshop build tested in the compatibility notes.
- Native bridge protocol `42.22-isocompanion-37`.

## 0.27.99 - The One That Got Away

- Find Wade Hensley at a secluded riverbank or hear his call on 90 MHz. Bring one spool of line and watch him get a bite six seconds after his bobber hits the water. Wade gets his old lure back and shares a fish fillet.
- Native bridge protocol `42.22-isocompanion-37`.

## 0.27.98 - The Evacuation

- Meet Joy and Brock in a locked room. Joy guards the door with a crowbar while Brock rests an injured leg. Bring them a running car and tell Joy it is ready to receive two antibiotics and two bandages. The pair leave in the car you give them, with its cargo.
- Native bridge protocol `42.22-isocompanion-37`.

## 0.27.97 - One set of Strange Folk helpers

- Share the small helpers that most Strange Folk encounters each carried a copy of: finding the member's actor, checking whether the player stands close and can see them, reading the story, searching an inventory, taking lines in turn, the radio-edit text, saved numbers and the world clock. Sixty-three encounters now use one shared set; about a thousand lines of copies go, and nothing a player sees changes.
- Encounters whose version does something different keep their own.
- Test the shared helpers directly in every routine run.
- Native bridge protocol `42.22-isocompanion-37`.

## 0.27.96 - Strange Folk rules live with each encounter

- Keep every rule that belongs to one Strange Folk encounter in that encounter's own code. The shared faction code now names no encounter: it keeps what every story shares and asks the encounter the rest.
  - Saved-story checks: Caleb, the forest storyteller, Delbert, the locked-room survivalist, Vera, Eli, Nate, Earl, Milli, the Purdys and the seven animal encounters.
  - Placement checks when an encounter is set up: Earl's fuel posts, Milli's bedroom, Arthur's bedroom, the costume ambush's living room and the Purdys' trade post.
  - Which site details a story saves, Bob's upgrade of older gun shop saves, Ruth Ann staying gone, Loretta's unread note, the Tupelo boys' blessing, Gale's and Bonnie's answer to shoplifting, and June hearing about rabbits hurt near her place.
- Everything behaves and restores exactly as before. A new encounter no longer has to change the shared faction code; the 0.27.64 gun shop field rename showed why that mattered.
- An encounter rule that fails with a script error now falls back to the normal faction behaviour, or refuses that restore, instead of breaking it.
- Test these rules through the faction code, including Eli's, Nate's and the Purdys' saves, Milli's bedroom posts, theft in a story's house and June's rabbits, none of which a test covered before.
- Native bridge protocol `42.22-isocompanion-37`.

## 0.27.95 - Dead code and shared restore checks

- Remove 58 functions that nothing in the mod, its tests or its tools called any more, with the helpers and one menu text that only they used. About 425 lines go; nothing a player sees changes.
- Check saved base life, community, faction, faction-world, infection and diary documents with one shared set of number, list and limit checks instead of six copies. Every restore keeps its own error wording.
- A diary save whose lists have gaps is now always refused, as the other saves already were. The old diary check could let some gapped lists through.
- Test the shared checks directly in every routine run.
- Native bridge protocol `42.22-isocompanion-37`.

## 0.27.94 - One test definition and a missing status label

- Show "heading for shelter" for a companion walking to shelter during a Handover. The companion panel had no status text for it.
- Remove two camp-argument voice pools that nothing could speak since camp arguments became scenes.
- Define every Lua test scenario once, in the release checks. The roughly 190 scenarios of the former on-demand suites are Extended groups that every release run includes; routine runs skip them. Ten native tests and the live-probe static suite join release runs, and five source-only contracts join Source CI.
- Replace the 68 per-suite runner scripts with `scripts/Run-TestGroups.ps1` for focused runs, remove four Java tests of code that no longer exists, and repair the stale checks the move uncovered.
- Native bridge protocol `42.22-isocompanion-37`.

## 0.27.93 - Taxi turnaround and gun shop siege

- Let a car that ends a cramped turnaround facing along its road but beside it, nose to a kerb corner, turn in a few slow moves to face its lane and drive on. Markus's radio fare no longer turns a short ride into a long loop round the block.
- Retry the same road once when a car is blocked right where its trip starts, instead of steering the whole route away from its own position.
- Have Bob cover his open shop door from a few steps back when the dead come at it, so he sees them and fights instead of waiting behind the counter while they stand outside.
- Run the gun shop encounter harness in the release checks, and repair five live probes that had fallen behind the game and the mod.
- Native bridge protocol `42.22-isocompanion-37`.

## 0.27.92 - Shelter and site survey recovery

- Let a leader escaping from inside a horde's danger zone rejoin its checked shelter route after a brief stumble, while still refusing any step back toward the horde.
- Check the shelter route with the same step rule in the survey, when movement takes it over, and on every rejoin.
- Survey again from where the leader stands when a checked shelter route or waypoint is refused, up to three times per house, instead of ruling the house out at once. Crews outside a walking return also retry before they hold.
- Keep discovered site entrances and shelter houses when the leader takes a few steps, and restart only the route check from where the leader now stands.
- End site and shelter surveys that cannot answer within about a minute of work. A site survey that runs out counts toward the thirty-second give-up timer.
- Run the expedition restart and shelter route hand-off harnesses in the release checks, and repair the expedition map test runner.
- Native bridge protocol `42.22-isocompanion-37`.

## 0.27.91 - Emergency shelter search

- Spread blocked-return shelter surveys across frames so nearby residences get turns on the shared planner.
- Keep the crew seeking cover while the survey is pending and hand the verified indoor route to companion navigation.
- Native bridge protocol `42.22-isocompanion-37`.

## 0.27.90 - Bounded expedition site approaches

- Advance loaded exterior approach surveys across frames with the resumable companion route planner.
- Count confirmed approach failures toward the return timer and pause the timer during a survey.
- Native bridge protocol `42.22-isocompanion-37`.

## 0.27.89 - Scavenging loot scoring

- Reuse item classification, admission, and equipment upgrade scores during scavenging selection.
- Recheck live storage permissions, item safety, and carrying capacity before transfer.
- Native bridge protocol `42.22-isocompanion-37`.

## 0.27.88 - Navigation and clothing diagnostics

- Reuse navigation helpers to restore room for new declarations in the debug compiler, and share the path state update for verified routes.
- Skip clothing trace scoring and classification when the trace is disabled or its reporter is unavailable.
- Native bridge protocol `42.22-isocompanion-37`.

## 0.27.87 - Expedition entry and horde hold recovery

- Survey verified alternate entrances when the first approach is locked.
- Recheck blocked walking returns when a stalled retreat no longer needs movement ownership.
- Fit spare elbow and knee pads to the free side when companions have two pads for the same side.
- Native bridge protocol `42.22-isocompanion-37`.

## 0.27.86 - Radio restore on game load

- Restore companion radio and TV power state without requiring a placed device or powered world tile.
- Native bridge protocol `42.22-isocompanion-37`.

## 0.27.85 - Camp work and expedition follow-up

- Recheck Purdy window shots at impact using the authored 3D firing lane.
- Skip repeat inventory scans for baited fishing rods and reuse load checks while planning sorting batches.
- Keep progressing floor-sorting route surveys until they finish or hit the search limit.
- Retry a stalled walking return when the crew can verify a different safe first leg.
- Native bridge protocol `42.22-isocompanion-37`.

## 0.27.84 - Full-squad expedition recovery

- Reuse inventory preparation during Search and keep the leader's carry check lightweight.
- Protect companion allies when native firearm shots resolve.
- Recheck a blocked walking return when the crew can verify a safe route.
- Native bridge protocol `42.22-isocompanion-37`.

## 0.27.83 - Expedition search recovery

- Give blocked site searches a bounded pass and reconsider an entrance when it becomes accessible.
- Retain other viable shelves when the selected shelf becomes unavailable, and discard stale selection state when switching search modes.
- Verify the locked-container and item removal checks against the pinned Build 42.22.2 runtime.
- Native bridge protocol `42.22-isocompanion-36`.

## 0.27.82 - Expedition scavenging routes

- Choose expedition loot sources using verified approaches so companions can move on from an unreachable shelf.
- Keep the path to the selected shelf and use an accessible closed door when the route calls for it.
- Native bridge protocol `42.22-isocompanion-36`.

## 0.27.81 - Routine scan cadence

- Check camp antibiotic supplies when a companion has a locally infected wound. Reuse quiet-care checks while keeping current wound and item checks for treatment.
- Refresh the camp stock report after known stock changes and check again periodically. Quiet body checks and the live vitals summary read fewer native details.
- Suspend panel refreshes while hidden and pause repeated empty opportunistic loot searches. Nearby inventory buttons and active transfers keep their existing behavior.
- Spread routine scan starts across frames while keeping urgent checks and active work responsive.
- Native bridge protocol `42.22-isocompanion-36`.

## 0.27.80 - Camp and inventory frame time

- Reuse medical-kit checks, surplus-item searches, and leader movement checks within each companion decision. Keep hostility and line of sight current.
- Reduce repeated sorting, storage resolution, and camp maintenance work while checking availability and ownership when workers actually move items.
- Scan for nearby companion inventories once per loot-pane rebuild, including refreshes triggered by a companion entering or leaving reach.
- Native bridge protocol `42.22-isocompanion-36`.

## 0.27.79 - Camp job recovery

- Floor sorting checks whether marked storage is available and waits without repeatedly assigning a worker when the same item still has nowhere to go.
- Preserve exact item identities in saved shelf-sorting batches. A batch whose owner cannot be verified waits for review while other companions can sort.
- Give workers time between checks for missing rope across different log stacks. Camp jobs explain missing rope, unavailable storage, and cleaning supply weight.
- Mark separate chambers on the same appliance or cabinet. Workers use the selected chamber's rules and respect native locks and item restrictions.
- Native bridge protocol `42.22-isocompanion-36`.

## 0.27.78 - Camp and expedition performance

- Stage the camp return save across updates. The crew transfers to camp after the exact delivery record reaches disk.
- Reuse the trunk lookup within each cargo report and skip unrelated activity checks for companions assigned a specific camp job.
- Reuse completed furniture searches when companions look for a place to read.
- Native bridge protocol `42.22-isocompanion-36`.

## 0.27.77 - Expedition flow

- Crews approach separate assigned doors where possible. Reachable zombies
  pause boarding, and the squad radios a hold when contact is available.
- Crews with restock and base duty enabled hand off at their marked camp once
  the primary map owns the crew and arrival. Pending cargo keeps its receipt.
- Expedition debriefs can reopen the accepted plan for a fresh review and
  confirmation.
- Bridge protocol `42.22-isocompanion-36`. World save schema 3.

## 0.27.76 - Expedition car keys

- Crews leave the original key in the ignition when they finish with an
  expedition car. A later Send Home trip can use the key already in that car.
- Bridge protocol `42.22-isocompanion-35`. World save schema 3.

## 0.27.75 - Expedition driving

- Expedition road routes use double the previous turn speed targets.
- A short reverse corrects the car's angle when its bumper is blocked at a bend.
- A refused parking approach logs the obstacle and its map coordinates.
- Bridge protocol `42.22-isocompanion-35`. World save schema 3.

## 0.27.74 - Camp parking and downtime

- Base-duty companions leave camp parking for shelter before starting quiet
  downtime. Unloading and other assigned work keep their normal priority.
- Bridge protocol `42.22-isocompanion-35`. World save schema 3.

## 0.27.73 - Review fixes, medical and needs voices

- While EMMA is off, a desk drawer held by a locked computer opens like
  ordinary furniture. Its lock returns when EMMA is turned back on.
- A scavenger only sets down a find from its current outing. Finds it took
  back to camp, including ones later issued to it from camp storage, are kept.
- A medic taking out healed stitches or a healed splint now says so,
  instead of using lines meant for a fresh wound. Splint lines no longer
  assume the break is in a leg.
- A medic speaks when handing over painkillers or antibiotics, and the
  patient answers in their own words. A companion who takes a dose alone
  no longer thanks anyone.
- Patients react to each procedure: removing a bullet or glass, cleaning a
  burn or wound, stitching, and taking out stitches or a splint.
- Every procedure and medicine has more lines, with variations for each
  companion's personality.
- Hunger, thirst and tiredness lines are rewritten to sound like a tired
  person rather than a report. Some of them swear, with clean versions when
  profanity is off.
- Bridge protocol `42.22-isocompanion-35`. World save schema 3.

## 0.27.72 - Camp floor sorting fix

- Petrol-tagged items with missing fluid data use their regular storage
  category and let floor sorting continue.
- Bridge protocol `42.22-isocompanion-35`. World save schema 3.

## 0.27.71 - Rosewood expedition recovery

- Returning scouts can leave a lone seated or downed zombie behind when
  the next walking step is clear and increases separation.
- Walking crews can hand off near the camp core once they have reached the
  marked camp and assembled on the correct floor.
- Companions wait for the native action graph to reach idle before opening
  a window, then recheck their standing position and the latch.
- Bridge protocol `42.22-isocompanion-35`. World save schema 3.

## 0.27.70 - Expedition work and returns

- Fishing crews reserve room for fish and pack at most two light bycatch
  items within a shared half-weight allowance. The debrief counts bycatch.
- Anglers compare reachable casts at the assigned bank and resurvey after
  repeated debris pulls.
- Walking expeditions remember a stalled waypoint across retries and look
  for another reachable camp approach when the usual way in fails.
- Supply crews check paths through alternate entrances to the selected
  building before starting their search.
- A repeated return order leaves a fuel crew on its drive home after station
  cleanup. Trips already caught in that state can resume.
- Bridge protocol `42.22-isocompanion-35`. World save schema 3.

## 0.27.69 - Expedition departure routes

- Straight walking expeditions that finish packing on another floor use a
  local stair route before continuing to their destination.
- Crews staging at a vehicle stay on expedition duty during safety pauses, so
  a fuel carrier can resume loading without being sent to sit indoors first.
- Crews report sustained work pauses over a connected radio. Time spent
  waiting for a safe search or fishing spot is credited toward the work timer,
  up to the planned turn-home time.
- Bridge protocol `42.22-isocompanion-35`. World save schema 3.

## 0.27.68 - Expedition packing

- Companions make room for expedition cargo before topping up ordinary supplies.
  They carry a light travel kit and look for extra provisions within reach.
- Fuel crews reserve room for a full can during packing. Companions can use
  carried bags or safely store surplus when the planned cargo needs more room.
- Bridge protocol `42.22-isocompanion-35`. World save schema 3.

## 0.27.67 - Watering route recovery

- Watering jobs pause when a companion spends too long unable to reach the
  plot. The camp names the plot, and the companion returns the watering can
  or leaves it reserved for recovery before taking other work.
- Bridge protocol `42.22-isocompanion-35`. World save schema 3.

## 0.27.65 - Tall fences and expedition returns

- Companions look for a route around tall fences when severely winded.
  They favor nearby openings even when rested and pause trying tall fences
  after a failed climb.
- Exhausted timber carriers sit to recover and resume hauling automatically.
  Logs stay reserved in the trunk or with their current carrier. The Expeditions
  panel shows when the crew is recovering or a route is blocked.
- A logging crew that leaves its car outside camp walks into the marked area
  to meet the player. The expedition can close while timber delivery is pending.
- Bridge protocol `42.22-isocompanion-35`. World save schema 3.

## 0.27.64 - Logging expedition unloading and save recovery

- Logging crews returning by car use reachable camp storage or a marked
  Sorting Floor. A clear shared Camp overflow tile near the car handles logs
  when those destinations are unavailable.
- A crew member can unload one log while over their normal carry limit, with
  a verified same-floor route and enough physical inventory space. Logs wait
  in the trunk while a usable route or destination is unavailable.
- Restored expeditions recover the saved companion view and pause between
  retries while the game is still loading it.
- Older saves from Kenley's gun shop siege restore the companion and the
  number of zombies already spawned.
- Sorting Floor workers can finish pickups after their animation ends.
  Background saves give ongoing inventory transfers time to settle.
- Bridge protocol `42.22-isocompanion-35`. World save schema 3.

## 0.27.63 - EMMA performance and sandbox access

- EMMA extracts follow-up keywords as replies use them. This avoids a long
  game-thread pause when a computer answers its first question.
- **Enable EMMA** in Living Fellows sandbox settings controls player access to
  computers, computer recovery and maintenance, and EMMA's radio grid reports.
  It is on by default.
- Bridge protocol `42.22-isocompanion-35`. World save schema 3.

## 0.27.62 - Camp overflow and scavenged loot swaps

- Companions try marked storage first. When eligible storage is full, they
  put useful surplus on a Sorting Floor or create one shared Camp overflow spot.
  Floor sorting moves the same items into storage when room opens up.
- At their carry limit, scavengers can set down one lower-priority item they
  picked up to make room for a clearly better find. Favorites, equipped gear
  and reserved supplies stay protected.
- Scavengers prefer the lighter of two equally useful finds.
- Bridge protocol `42.22-isocompanion-35`. World save schema 3.

## 0.27.60 - Prepared cleaning buckets

- Camp cleaners use a prepared bucket when the bucket and tool fit within
  their normal carry limit.
- A cleaning supply recheck can find buckets refilled in place on marked shelves.
- Prepared buckets that are too heavy are reported as a carrying problem when
  there are no other usable supplies.
- Bridge protocol `42.22-isocompanion-35`. World save schema 3.

## 0.27.59 - One edition at a time, and uninstall after a game repair

- `Install.bat` checks registered Steam libraries for a Living Fellows Workshop
  copy, including downloads Steam has listed but hasn't finished. When one is
  present, installation stops and opens the Workshop page so you can unsubscribe.
- When a Workshop or upload copy is active alongside a standalone installation,
  the game shows a "Two copies installed" notice, including with older bridges.
  **Review** opens Support with the detected editions and removal instructions.
- The bridge reports where it was loaded from and its release, without any
  local path.
- `Uninstall.bat` now works after Steam's **Verify integrity of game files**,
  a game update or a PZO install has rewritten the launcher. It used to refuse
  and leave the mod installed. A launcher that no longer uses Living Fellows
  is left unchanged; when PZO took over the launcher, only the Living Fellows
  classpath entry is removed.
- Uninstall removes both forms of the Living Fellows ID from the default mod
  list, including the form with a leading backslash. Saves keep their own lists.
- Install warns about a Workshop upload staging copy, and uninstall names a
  Workshop subscription or staging copy that keeps loading after it.
- Running `Uninstall.bat` again after a finished uninstall says nothing is
  installed instead of failing.
- Clearer messages when the game is still running or uninstall fails.
- The Windows ZIP includes the installation and troubleshooting guide.
- Bridge protocol `42.22-isocompanion-35`. World save schema 3.

## 0.27.58 - Wood expedition departure and nearby cancellation

- Wood crews can finish packing away from their parked vehicle when the
  crew, vehicle and camp storage can support short log hauls later.
- Right-click a nearby expedition crew member and choose **Cancel expedition**
  to call off the trip in person. Before boarding, the crew leaves the car
  parked and settles its equipment before rejoining camp.
- After a radio recall or a call-off in person, the wood and fuel trip report
  says the crew was called back instead of showing a generic "task stopped"
  message with retry advice.
- A cleaner no longer stays on "Finding cleaning supplies" when a prepared
  mixture is too heavy to carry and the tool, cleaner, bucket and water sit in
  four other places.
- Bridge protocol `42.22-isocompanion-35`. World save schema 3.

## 0.27.57 - Prepared cleaning mixtures in storage

- Cleaners check marked shelves for newly stocked mixtures before making a
  batch or using straight cleaner. A usable prepared mixture takes priority.
- Bridge protocol `42.22-isocompanion-35`. World save schema 3.

## 0.27.56 - Camp hauling, cleaning and supply searches

- A companion waiting to finish a loot animation can resume the same route
  to a floor item when the animation releases movement.
- When two companions meet in a narrow passage, the worker with right of
  way can still ask the other to step aside after a delayed update. The
  companion giving way enters the passing space before it stops.
- Cleaners skip water sources that have been removed from the map. Camp job
  selection checks the reachable work before surveying cleaning supplies.
- Expedition preparation searches busy shelves over several updates and
  checks stock limits only for items the crew can use.
- Loading Caleb Hensley's clearing now restores his faction and its members.
- Bridge protocol `42.22-isocompanion-35`. World save schema 3.

## 0.27.55 - Egg collection and camp instructions

- If someone else takes an egg a farmer was about to collect, the farmer can
  return to other chores. Older saves can also clear the unfinished collection
  once the nest and the farmer's pack can be checked.
- The wood-trip map and camp computer show distances in meters. Camp work
  notices now describe the equipment, supplies or space a companion needs.
- The lock screen tells you to confirm **Other ways in** before opening the case.
- Bridge protocol `42.22-isocompanion-35`. World save schema 3.

## 0.27.54 - Infection crisis recovery and building computers

- An old infection crisis now closes when its companion is permanently gone.
  The camp clears the watch, quarantine or exile order that belonged to the
  crisis. A companion who is away or waiting to return keeps their crisis.
- Building computers describe the lighting relays and generator controls on
  the Circuits page. Their messages now distinguish an unpowered floodlight,
  an unresponsive lock and a generator that failed to start or stop.
- Bridge protocol `42.22-isocompanion-35`. World save schema 3.

## 0.27.53 - Camp staffing, work and medical recovery

- Companions leave the camp roster after their deaths are confirmed. Older
  saves clear stale residents during camp maintenance. Guard shifts, barricade
  upkeep, staffing totals and meal planning count the surviving residents.
  Companions who are away or waiting to be restored keep their roles and duty.

- A medic can return to duty when a patient dies during a visit. A patient who
  temporarily unloads keeps the visit and its reserved supplies.
- When a camp worker dies, another chef can start the next automatic meal and
  surviving workers can continue production, gathering and farming. Borrowed
  supplies lose the dead chef's claim. Food already in an appliance stays there.
- A new camp keeps its supply claims separate from an abandoned camp. A chef
  also leaves bowls and ingredients reserved for another meal in place.
- An uncertain dose now holds only that medicine. The hold expires after 24
  game hours once its native effects have cleared. An uncertain procedure holds
  only that procedure on the affected wound. Other wounds and healed stitch or
  splint removal can still receive care.
- If a dressing wash cannot be confirmed, the washer leaves that dressing in
  place and returns the rest of the batch. The job can then close without
  repeating the wash.
- Bridge protocol `42.22-isocompanion-35`. World save schema 3.

## 0.27.52 - Report a bug from the pause menu

- Choose **Report a Living Fellows bug**, describe what happened and enter the
  steps you took. Review the draft in-game before opening it on GitHub.
  You can also copy the reviewed link and open it in a browser yourself.
- Reports include the mod and game versions, the bridge protocol and up to
  five recent Living Fellows diagnostic summaries. The game filters known
  account and save identifiers and checks for file paths before building a link.
- Bridge protocol `42.22-isocompanion-35`. World save schema 3.

## 0.27.51 - EMMA listens for distress

- When EMMA cannot otherwise place a personal disclosure, she can now
  acknowledge distress or ask whether the player is safe. These replies use
  the existing private conversation and follow-up controls.
- Bridge protocol `42.22-isocompanion-35`. World save schema 3.

## 0.27.50 - Shelter recovery review

- Match the static blockage reason navigation actually emits. Individual native
  path failures, stalls and timeouts can recover without banning a reachable house.
- Hold an unloaded shelter target for up to 30 seconds. Expired streaming waits
  select a loaded alternative without counting the unloaded house as a failure.
- Briefly loading and unloading the same shelter no longer restarts the wait.
- Keep pending rescue-area loaders until their companion joins. Retry if both
  ownership and slot are lost, without taking another view's ownership.
- If a companion cannot load during takeover, the player can choose another
  successor. A quarantined companion also releases the rescue view so the
  next stranded follower can use it.
- Bound moving shelter loops with a 60-180 second route-based service budget.
  Preserve consumed budget and route length through saves; streaming waits and
  long interruptions cannot consume the whole allowance. Real indoor arrival,
  standing Follow, emergency control and existing retry limits remain intact.
- Bridge protocol remains `42.22-isocompanion-35`; world save schema remains 3.

## 0.27.49 - Power Night

- Discover EMMA's county archive at an unlocked computer. Separate TV and radio
  channels air nightly from 20:00 to 21:00 while the original or restored grid
  supplies power. Outages and late arrivals rejoin the current programme.
- Start with three VHS and three audio recordings. Copy compatible recordings
  at EMMA, keep the physical originals, and expand the world-shared archive.
- Available camp companions can share a TV, react and discuss recent programmes.
  Guard duty, orders, urgent needs and emergencies retain priority. Players
  control receivers, tuning and volume.
- Preserve original tape lessons across reruns, saves and companion Handover.
  Verified attendance grants a small nightly mood benefit shared across receivers.
- Fix companion TV XP being silently discarded by the stock player-only helper,
  and keep survivor identity when Handover prepares its durable receipt again.
- Bridge protocol remains `42.22-isocompanion-35`; world save schema remains 3.

## 0.27.48 - Rescue shelter retry

- Stranded followers choose another nearby shelter after a locked entrance,
  failed route or sustained lack of movement. Failed houses are temporarily
  excluded; after eight failures the companion holds and retries after cooldown.
- Preserve Follow, emergency control and real radio reception. Shelter arrival
  is reported only after the companion physically reaches an interior.
- Cover locked-house fallback, saved targets, late results, combat interruptions
  and bounded retries in regression checks and native rescue/reload acceptance.
- Bridge protocol remains `42.22-isocompanion-35`; world save schema remains 3.

## 0.27.47 - Expedition departure cargo recovery

- Prevent a wood, fishing or shared expedition departure from waiting forever
  on a previous camp sorting receipt after an item has moved or its storage is
  unavailable. Keep each item's actual owner and mark verified carried camp
  supplies for later return; never recreate missing cargo.
- Cover both crew handoffs, cold receipts and large inventory searches in the
  cargo gate. Ordinary sorting cancellation retains its exact-return contract.
- Bridge protocol remains `42.22-isocompanion-35`; world save schema remains 3.

## 0.27.46 - The Handover

- After the player's death, pause and choose a successor: create a normal new
  survivor at the marked camp, or permanently take over a living recruit where
  they are. Takeover keeps their native identity, skills, equipment and medical
  state. Fresh survivors use the ordinary creator and starting equipment.
- Keep the camp, duties, recruitment, relationships and discoveries. The previous
  player's corpse and possessions follow the game's normal death lifecycle.
- Separated followers keep their standing order while seeking nearby reachable
  shelter. Help and arrival reports require working radios, compatible channels,
  range and actual reception. Contact or a new order ends the shelter hold.
- Give stranded crew the companion view while remote expeditions and Base Watch
  are durably suspended. Resume the activity after shelter or reunion. Taking an
  eligible on-foot expedition member removes them from its roster; unresolved
  vehicle, resource or delivery ownership gives a visible temporary refusal.
- Persist an interrupted transfer until the exact native player row is committed.
  Retired companion identities cannot reload as duplicate NPCs. EMMA remembers
  the former operator and greets the successor at their next ordinary terminal.
- Keep ordinary respawn, menu and quit controls. Camp arrival checks floor,
  obstruction and fire; danger remains when play resumes. Single-player only.
- Bridge protocol is now `42.22-isocompanion-35`; world save schema remains 3.

## 0.27.45 - LARCH/KEY card recovery

- Recover damaged magnetic stripes from an owner's access card and the reader's
  last swipe. Compare the reads, fill the missing digits, and use the badge sum
  to check your answer. Correct digits and reader hints survive reloads.
- Find the card in another nearby drawer or beside the computer. Its own
  interlocked drawer is excluded. Some owners took their card away; the reader
  log still provides a complete recovery path.
- The stripe workbench has larger digit cells, mouse choices, keyboard entry
  and a compact fallback, with a small original card-reader illustration and
  original swipe/read sounds. Inventory swipes use the exact selected card.
- Higher Electrical reduces gaps and decoys and gives more attempts. After a
  one-hour lockout, verified digits remain; nearby skilled companions can help.
- After unlocking, encode the owner's card as a reusable service card. Later
  LARCH/KEY readers retain one gap; other recovery tools keep their own rules.
- The Director and Recovery Log now retain ten lock kinds. Existing LICENSED
  operators keep their title; new licences include the card reader.
- Bridge protocol remains `42.22-isocompanion-34`; save schema remains 3.

## 0.27.44 - Stitching and medicine

- Companions close deep wounds with a suture needle or a reusable needle and
  thread, then apply a fresh dressing. Glass, danger and missing supplies keep
  stitching from starting. Nearby companions with better First Aid can help.
- Painkillers wait for stronger pain and for the previous dose to finish, with
  a limit of four doses per game day. Camp medics can administer carried medicine
  to another resident through the same claimed treatment pipeline.
- Antibiotics treat persistent local wound infections after disinfection, or
  when disinfectant is unavailable. Scarce camp doses go to the worst eligible
  wound infection. They do not treat Knox and stay out of ordinary food choices.
- Medics retain clean dressings, painkillers, a stitching kit and available
  removal tools. Needles and thread can come from permitted Crafting or Tools
  storage without changing their storage categories.
- Dose history and unfinished treatment receipts survive reloads. Uncertain
  effects retain their exact supply evidence and prevent repeated dosing.
- Surgical First Aid XP now reaches companions through the native award API,
  retaining normal multipliers. Earned progress below the first skill level is
  captured and restored without applying those multipliers twice.
- Bridge protocol remains `42.22-isocompanion-34`; save schema remains 3.

## 0.27.43 - Camp medical care

- Companions remove bullets and glass with suitable tools, clean burns and
  disinfect wound infections through the existing claimed treatment pipeline.
  Covered procedures wait for a fresh dressing; burn care reserves separate
  cleaning and replacement dressings.
- Treatment rechecks safety, contact, supplies and the exact patient before
  committing. Interrupted care keeps its verified effects and finishes any
  outstanding dressing or supply return without repeating surgery.
- On-duty camp medics visit other residents who need care. Patient holds yield
  to danger and player treatment. Busy or absent medics fall back to self-care
  after a bounded wait, with one job retained for each patient.
- Disinfection respects native alcohol strength and dose limits, preserves
  protected supplies and drinking water, and waits for the current alcohol to
  expire and at least two game hours before another dose.
- Bridge protocol remains `42.22-isocompanion-34`; save schema remains 3.

## 0.27.42 - Companion medical maintenance

- The wound panel shows stitches, splints, lodged objects and healed dressings.
  Healed dressings and splints on healed bones remain visible without counting
  as active injuries. Internal treatment scores are no longer displayed.
- Companions remove ready stitches and splints after bones heal, through the
  existing claimed treatment pipeline. Covered stitch removal waits for a fresh
  dressing, and interrupted redressing retains its patient-specific obligation.
  Minor scratches and cuts use plain dressings before scarce sterile supplies.
- Personal bandage washing takes priority when clean dressings run out and
  washes up to eight carried pieces per visit. Camp workers can wash permitted
  stored dressings and return verified outputs to Medical storage.
- Away from a reachable water source, companions can wash with carried water
  through the native recipe. They use tainted water first, protect loaned items,
  and leave at least one litre when consuming usable drinking water.
- Bridge protocol `42.22-isocompanion-34` adds stitch and splint facts, including
  injuries hidden under dressings. An older bridge keeps saved companions
  waiting for the correct environment without exhausting restore attempts.

## 0.27.41 - Storage category hardening

- Fishing companions recheck the food shelf they chose before putting a catch
  away. If it is relabelled while they walk there, the catch goes to a shelf
  still marked for food instead.
- Burning that stops because the fire spread beyond the pyre now says so in
  the camp panel, and that it waits for Retry, instead of reporting an
  unknown stop.
- Companions asked what they are doing name forcing entry, returning a
  borrowed crowbar, stocking the first aid kit, showering and camp pickup
  trips instead of saying they are busy with a job.
- The on-demand core, gameplay and UI test suites load current modules and
  fixtures again; expectations predating native washing, showers and camp
  feedback were updated.
- Pending logistics deposits recheck the selected storage mark, category,
  container and deposit permission before transferring. Changed destinations
  leave the exact item with the companion for a later storage check.
- Farmers collecting manure also find a shovel or rake kept in Weapons
  storage, as plowing and building do. Sorting leaves those dual-use tools on
  Weapons, so manure work could report a missing tool while one was there.
- Storage routing uses native item purpose before filename fragments. Medical
  kits and instruments, work equipment, water containers, maps, bags and weapon
  parts go to their dedicated shelves. Raw components go to Crafting; usable
  building supplies go to Construction.
- Logistics deposits share the camp sorter's certain storage policy while
  preserving combat and loadout roles. Correctly shelved dual-use hand tools
  remain valid in either Tools or Weapons.
- Reusable garbage bags are kept as carry gear rather than loose trash.
- Milking finds eligible vessels in Farming, Water, Tools and Crafting, with
  exact staging/recovery receipts. Animal cleaning also finds cleaner in Tools.
- Builders and farmers can find eligible dual-use tools retained in Weapons
  storage, using the same withdrawal, reserve and ownership protections.
- General source remains intake storage. Full, unavailable or restricted shelves
  retain the existing ownership and capacity protections.
- Bridge protocol remains `42.22-isocompanion-33`.

## 0.27.40 - Cleaning tools and camp storage

- Mops, brooms and other items with the game's cleaning-tool tag go to Tools
  rather than Weapons, in camp sorting, floor intake and cargo/loadout choices.
  Sorting can correct cleaning tools already filed on other marked shelves.
- Cleaning waits through its normal post-action pause before returning borrowed
  tools, preventing that pause from being mistaken for a failed storage path.
- Camp storage help explains that General source holds unsorted supplies
  and sorting moves them into the dedicated shelves.
- Bridge protocol remains `42.22-isocompanion-33`.

## 0.27.39 - Reading on trips and camp decision controls

- Passenger reading follows the vehicle instead of being interrupted whenever
  the car moves. Leaving or changing seats, taking the wheel, danger and new
  orders still interrupt the chapter without awarding unfinished pages.
- Camp decision buttons refresh their revision even when the same outcome is
  chosen again, so later choices and returning to normal duty remain usable.
- An active watch decision is clearly marked as current, with its normal-duty
  release available alongside it.
- Bridge protocol remains `42.22-isocompanion-33`.

## 0.27.38 - Smooth turns on routes with several corners

- Companion drivers keep their lane between two junctions close together. A
  rounded corner now reads the width of the street it actually turns from,
  not the street before it, so the lane no longer jumps sideways where one
  turn ends and the next begins.
- A car leaving a driveway no longer swings towards the road centre before
  its first right turn.
- The last street before a parking driveway keeps its own lane width, even
  when the route turned onto it from a wider street.
- A companion whose saved spot is blocked when the game loads is placed on
  the nearest free tile in the same kind of place: outdoors stays outdoors,
  and indoors stays in the same building instead of the house next door.
- Bridge protocol remains `42.22-isocompanion-33`.

## 0.27.37 - Keep saved companions waiting for their bridge

- A missing Java bridge no longer exhausts a saved companion's restore attempts.
  The companion keeps waiting, with the original saved record retained, and can
  restore when the bridge becomes available.
- When PZO is running without the Living Fellows bridge, the error explains its
  Java-mod setting and approval step. Updated bridge files need approval again.
- Standalone installation and setup instructions explain PZO's approval step;
  installation leaves PZO's settings and approval choices intact.
- Bridge protocol remains `42.22-isocompanion-33`.

## 0.27.36 - Lane-to-lane junction turns

- Companion drivers turn from lane to lane at junctions instead of driving into
  the middle of the crossing. They keep their turn speed until they face the
  outgoing road.
- Checked turns use the car's wheelbase and each road's width. A blocked turn,
  including a bumper stop toward the far pavement, can return to the original
  corner once while keeping the normal obstacle stopping distance.
- Turning-route checks cover the full car width, so a narrow barricade cannot
  fall between scan lines and hide a clear passing route beside it.
- Drivers check behind before backing up briefly to make room for a blocked turn.
- Convoy followers, final approaches and parking keep their existing controls.
- Native bridge protocol remains `42.22-isocompanion-33`; use the matching
  0.27.36 bridge for these native driving improvements.

## 0.27.35 - Camp pickup

- Call a camp companion to collect you in an existing parked car. Review the
  suggested driver, car and roadside pickup point in one sheet, with overrides.
- Nearby companions following you can come along when the car has enough seats.
  Once aboard, choose Home or a destination on the map. The driver returns the
  empty car to its original camp and resumes duty after everyone gets out.
- Calls use real powered two-way radios or radio-equipped EMMA computers.
  Undelivered changes leave agreed orders in place; instructions given beside
  the driver or inside the car need no radio.
- Pickup reserves the companion view for the full journey, borrows Base Watch
  for remote driving and restores it when possible. Parked waits and held
  journeys have a saved journal and explicit Retry.
- Requires native bridge protocol `42.22-isocompanion-33` and its matching payload.

## 0.27.34 - Convoy parking recovery

- The first driving decision records and binds the player's lead car immediately.
  Getting out before the first convoy pulse now starts the normal parking attempt
  and its deadlines, rather than leaving the companion waiting indefinitely.
- A braking Hold pauses the current convoy without forgetting its verified lead.
  A temporary parking refusal can recover on the next attempt. Manual steering,
  moving cruise requests and full release still end that association.
- Parking arrival requires both cars to be stopped. A rolling or unreadable lead
  cannot produce a successful parking exit, and engine loss clears stale arrival.
- Native bridge protocol remains `42.22-isocompanion-32`; use the matching
  0.27.34 native bridge for these controller fixes.

## 0.27.33 - Closer convoy following and parking

- Follow cars match the lead car more closely, with a gap that accounts for
  speed and braking. A moving trail no longer triggers destination braking or
  an attempt to overtake the lead car. Other obstacles keep their normal brakes.
- When the player gets out, the follower pulls up behind the remembered car,
  aims for two metres between the cars' bodywork, stops, then exits. Overflow
  passengers stay seated through the parking approach.
- An unreachable parking position gives up after eight seconds without movement,
  or twenty seconds overall. The driver stops and uses the normal safe exit;
  moving cars, rejected wheel releases and blocked doors still wait safely.
- Native bridge protocol remains `42.22-isocompanion-32`; use the matching
  0.27.33 native bridge for the revised convoy controller and parking status.

## 0.27.32 - Release stalled storage surveys

- Route planning uses the bridge's fine duration clock, keeping coarse wall
  clock ticks from consuming a short search slice before it starts.
- Storage surveys track search and route-evaluation progress. Fifteen seconds
  without progress ends the attempt as unknown; expiry no longer silently
  restarts an unfinished search. Progressing work keeps its normal budget.
- A changing set of storage candidates cannot keep one ordinary deposit
  pending for more than ninety seconds. Unresolved items stay carried, enter
  the existing retry cooldown, and release the worker for another duty.
- Support reports show the logistics item, survey age, progress age, candidate
  count and search yield, separately from the companion's movement route.
- Native bridge protocol remains `42.22-isocompanion-32`.

## 0.27.31 - Stay With Me protection

- Stay With Me companions and seated visuals count as protected people. LF
  companions never select them as zombies, retaliate against them through stale
  foreign metadata, or accept direct melee, firearm, shove or stomp requests.
- LF's own native hit lists recheck live ownership before damage, protecting
  nearby Stay With Me bystanders from incidental swings and shotgun contacts.
  Ordinary zombies and the player's own attacks keep their native behaviour.
- Compatibility status appears in Support diagnostics. The optional adapter
  reads Stay With Me's public body markers and identity APIs without replacing
  its AI or changing zombie navigation. Built against Stay With Me 0.6.5.
- Native bridge protocol `42.22-isocompanion-32` requires the matching native
  payload so a stale bridge cannot silently omit incidental-hit protection.

## 0.27.30 - Close the gap and use the right skill

- Solo fighters step cautiously back into reach when a nearby group stops
  closing. Long guarded waits outside useful weapon range now have a limit.
- Combat reads the game's registered weapon categories. Planks use long-blunt
  skill, wrenches use short-blunt skill, and sledgehammers use long-blunt skill.
  A known untrained skill stays untrained.
- Heavy tools amplify actual fatigue in combat decisions. A fresh companion
  no longer treats the weight of a held sledgehammer as exhaustion. Endurance
  reserves and genuine exhaustion withdrawal remain in force.
- Ground finishers use the same posture-aware safety check when selected and
  executed. Two prone zombies no longer veto every finishing strike or stomp;
  a nearby upright attacker still blocks the opening.
- When the rear escape lane ends, fit solo fighters can turn into a separately
  verified sideways lane instead of backing to a field boundary.
- Short blades wait for enough time to recover from a native stab before
  another pursuer can reach grabbing distance. A bounded diagonal escape can
  change the pursuit angle when several walkers bunch together; an occasional
  normal defensive shove can open a strike or finisher.
- Native field coverage includes hand axe, plank, standard axe, wood axe,
  sledgehammer, wrench and kitchen knife, each against 0..5 zombies. Damage,
  stamina use, wear and zombie navigation remain native.
- Supports Project Zomboid 42.22.2. Bridge protocol `42.22-isocompanion-31`
  and save schemas are unchanged; bridge release metadata is updated.

## 0.27.29 - Make room for the next swing

- Fit companions fighting alone on open outdoor ground keep a local melee
  exchange against small groups: backstep, make a short turn-and-run when
  crowded, then face the pursuers and time the next swing for their weapon.
- Short blades wait for a useful opening. An older target commitment or a
  zombie falling down no longer turns that local footwork into withdrawal.
- Running needs a verified broad lane. Injury, exhaustion, flanks, blocked
  ground and squad withdrawal retain their existing safety responses; held
  posts and stairs retain their own combat handling.
- A watched companion no longer counts itself as nearby backup.
- Supports Project Zomboid 42.22.2. Bridge protocol `42.22-isocompanion-31`
  and save schemas are unchanged; bridge release metadata is updated.

## 0.27.28 - Tools find room on another shelf

- Companions returning borrowed tools try another marked Tools container when
  their original store is full. A full first store no longer hides the second
  or third. If all are full, they keep the exact tool until it can be stored.
- Tool returns respect deposit permissions and the space needed by the actual
  item. If a chosen shelf fills during the loot animation, they try another.
- Production jobs, borrowed crowbars, refuelling, vehicle upkeep and wood
  expeditions follow the actual return container so a successful deposit does
  not leave the tool marked as still owed to its original shelf.
- Verified with three real crates: the old version stops at a full first
  container; this version uses the second, then the third, and holds the tool
  safely when every container is full. Regression tests cover exact-fit
  capacity, permissions, unloaded stores and a shelf filling during Loot.
- Supports Project Zomboid 42.22.2. Bridge protocol `42.22-isocompanion-31`
  and save schemas are unchanged; the rebuilt bridge carries matching release
  metadata.

## 0.27.26 - EMMA hears more warning signs

- EMMA recognises more ways people hint at ending their life or hurting
  themselves: a chosen date or a decided end, "real life, not the game",
  saved-up medication, goodbye notes and giving things away, feeling like the
  reason others fight, punching walls or burning oneself, hoping a test comes
  back bad, "the only thing keeping me here", a past attempt, and slang such
  as "unaliving" and "ctb". She answers with care instead of a joke, the time
  or "I could not place that".
- Fewer false alarms on game talk: accidents ("killing myself by accident"),
  "i could kill myself for forgetting", "rather die than go back in there", a
  character who is about to turn, a save that is gone, a tally of game deaths,
  a cut from a broken window, and a modding question about an NPC dying.
- Warmer answers to everyday sadness (a breakup, debt, a lonely Christmas, a
  therapist away, an apology that carries bad news) and to put-downs with a
  reason attached ("so useless at building", "too stupid for this game").
- Measured on a fresh blind set from a separate writer, never seen while
  building this: 35 of 45 warning signs answered with care (28 on 0.27.25),
  false alarms on 5 of 45 game lines (6 on 0.27.25).
- Supports Project Zomboid 42.22.2. Bridge protocol `42.22-isocompanion-31`
  and save schemas are unchanged; the rebuilt bridge carries matching release
  metadata.

## 0.27.25 - Know when a door is lost

- Guards holding a door count the zombies they can see queued beyond it.
  Twelve at a door two guards can hold four of is now a withdrawal at once,
  not fifteen seconds of holding a door that cannot be kept; three still get
  fought at the door.
- A moment's lull while a crowd shuffles in and out of sight no longer
  restarts the guards' count toward falling back. A guard's own short
  retreats still do, so footwork alone never gives up a door.
- A door guard forced to retreat goes back into the room, never out through
  its own door into the queue.
- Supports Project Zomboid 42.22.2. Bridge protocol `42.22-isocompanion-31`
  and save schemas are unchanged; the rebuilt bridge carries matching release
  metadata.

## 0.27.24 - Doorways, wide stairs and pulling out together

- "Guard here" on a doorway holds. The front guard stays in line with the
  opening and fights the zombie coming through; the ones queued outside no
  longer count as attackers, so guards stop abandoning a door they can hold.
  A zombie staggered just through the opening is still the one in the door,
  not a breach.
- Climbers on a wide staircase are seen early on every column, not only the
  one beside the landing.
- When the group pulls out, the fittest armed fighter nearest the zombies
  covers the others for up to three seconds and tells them to go, then
  follows. It stops covering at once if it is hurt, winded, surrounded or has
  two zombies on it. Unarmed and hurt companions never cover.
- Safe ground: when zombies come at the group through a doorway or up the
  stairs within 4 m of you, and there are at least as many of them as
  fighters (or the group must give ground), followers take that doorway or
  stair top in front of you, the nearest one at the front. They never go
  upstairs on their own and never lead you anywhere. The spot is dropped when
  the group pulls out, when you move away, or once zombies are well inside;
  a companion forced out of its spot fights on without it.
- Supports Project Zomboid 42.22.2. Bridge protocol `42.22-isocompanion-31`
  and save schemas are unchanged; the rebuilt bridge carries matching release
  metadata.

## 0.27.23 - Ritual line and companion memories

- The More tab's ritual line shows its stage and completion count. It printed
  the raw placeholders `%1$s` and `%2$s`.
- Shared events (fights, alarms, homecomings, burials, arguments and the
  rest) were copied into each companion's own memories since 0.27.21 without a
  line of their own, so the journal and Talk repeated "I remember us getting
  through another day together." Each kind now has its own line. A run of the
  same event keeps one memory instead of pushing older ones out, and kinds a
  companion already records itself (joining, a rescue, a death) are no longer
  doubled. Saves that already hold repeated lines show each one once.
- Standalone uses the existing wrapper loader and bridge protocol
  `42.22-isocompanion-31` for Project Zomboid 42.22.2; save schema and native
  behavior are unchanged.

## 0.27.22 - Parked cars and conversation follow-ups

- Outdoor followers near parked vehicles can use the native polygon route to
  their formation goal, including short routes around a blocked line of cars.
  The reported parking scene still needs a live retest. Zombie navigation is unchanged.
- EMMA stops repeating an old context excerpt when a new question arrives.
  Offered topics, opinions, future questions, knock-knock names and complete
  guide titles now have their intended replies. Every identity variant names EMMA.
- Public hook explanations have real answers, bounded spelling correction and
  no whole-reply quote fallback. Suggestions withhold uncollected fragment labels.
  Private care retains priority and is excluded from public conversation context.
- One hurt survivor uses singular wording. The public fourteen-message chat is
  a strict regression fixture, alongside the existing conversation floors.
- From a second chat log: "tell me more" after an explained word continues the
  earlier subject, reference topics move on to a part not yet shown, and
  "what's its dangers?" gets the dangers. Excerpts no longer quote screen hints,
  and dysentery on the water card is explained. Heartsick or lonely answers to
  EMMA's help question, including near spellings, reach her support reply
  instead of a miss line. Style commands end a knock-knock joke, a reported
  find is not answered with a shelf count, and pronouns and short follow-ups
  refer only to subjects from the last two turns.
- Carries forward practical rest and visitor-record follow-up repairs. Standalone
  uses the existing wrapper loader and bridge protocol `42.22-isocompanion-31`
  for Project Zomboid 42.22.2; save schema and native behavior are unchanged.

## 0.27.21 - Conversation polish

- Computer locks share a command reader for punctuation, short synonyms,
  menu words, and spaced six-digit codes. Password and code proof remains
  with each original lock handler.
- EMMA accepts answers to her help question, expires unrelated pending
  questions, offers useful topics after a miss, and reads additional yes/no
  answers. Missed-input logs retain only permitted public reply context.
- Rare computers guard name capture and compare repeated rules by meaning.
  The seven older computer harnesses and the public talk/lock baselines run
  in Interface. The rebuilt playground offers all four voices.
- Public-reply hooks keep all four computers on their own subject through
  short questions and corrections. Bounded source excerpts retain negative
  and unknown findings; private conversation never becomes a public hook.
  Claims of office remain conversational titles, with no access privileges.
- Short follow-ups can ask for a definition, choose an offered alternative,
  propose a use or continue a procedure. Answers use the supplied public
  facts and retain uncertainty, without claiming to perform the work.
- EMMA's practical reference covers 27 topics with six facets, checked against
  installed 42.22.2 data. In-world guidance comes before labelled game steps.
  Named injuries, supply counts and reports keep their existing fact readers.
  Weather quips match observed conditions, and an accepted test-tone offer
  produces the local terminal sound.
- Community history retains witnessed event details and permanent landmarks,
  with small event references in companion memories. Optional malformed facts
  are quarantined, and the actual 0.27.18 community serialization still loads.
- Camp conversations use tagged scenes with personality-based replies,
  two-clock scheduling and immediate interruption. Major events receive one
  deferred group reaction. Arguments name their shared reason, can leave a
  bounded grudge, and lead to reconciliation; companion comfort is modest.
- Companions recall witnessed save events by place, date, anniversary and
  similar experience. Heard accounts keep their teller and only spoken facts.
  Saved compact speech history preserves variety across reloads; deeper
  relationship and background layers unlock with time and trust.
- Project Zomboid 42.22.2; bridge protocol `42.22-isocompanion-31` and save
  schemas are unchanged. Zombie navigation remains native.

## 0.27.20 - Leave base duty without losing supplies

- Fix Windows standalone startup with PZO: use its Java mod loader instead of
  a launch-time Java agent, and mark the standalone payload for that loader.
  Reinstalling repairs the previous owned launch option while retaining PZO's
  launcher and settings. Normal launch and uninstall remain reversible.

- Follow and other direct orders explain the actual work or storage blocker
  instead of displaying a cancelled-conversation message.
- Orders wait up to 20 seconds for previous work to release its supplies and
  actions. A newer order replaces the queued request; a timeout reports the
  remaining problem and leaves manual retry available.
- Missing haul storage or uncertain cargo references no longer permanently
  trap a companion on base duty, including after reload. Existing items stay
  where they are; verified carried camp stock is kept for later storage when
  the companion returns to base duty. Missing items are never recreated.
- Base Watch leaders still need their watch ended before changing duty.
- Supports Project Zomboid 42.22.2. Bridge protocol `42.22-isocompanion-31`
  and save schemas are unchanged; the rebuilt bridge carries matching release
  metadata. Zombie navigation is unchanged.

## 0.27.19 - Focus fire and moving reloads

- Gunners keep a viable firing target and prefer finishing wounded enemies,
  while making space from the closest upright threat. Immediate defence,
  rescue, player targeting and withdrawal still take priority.
- Native reloads and racking can continue while walking. Distant sightings
  no longer repeatedly interrupt gun service, and completed shot/rack input
  no longer blocks the next reload. Running remains excluded during service.
- Restored the companion's own native aiming/body query. Native collision,
  hit rolls, damage and ammunition remain authoritative; zombie navigation
  is unchanged.
- Recorded 100 live solo trials at Aiming/Reloading 3: 28 clears, 67 timeouts
  and 5 withdrawals. Shotguns cleared 16 of 20 waves; rifle effectiveness
  remains unresolved. This is not a claim of complete firearm calibration.
- Supports Project Zomboid 42.22.2. Bridge protocol `42.22-isocompanion-31`
  and save schemas are unchanged. Lua and the rebuilt native bridge ship
  together with matching release metadata.

## 0.27.18 - Keep zombie navigation native

- Removed LF's zombie path refreshes from targeting, close attack support and
  stair observation. Zombies choose their own routes; companion detection and
  native damage support remain in place.
- Stair test setups now keep the player on the defenders' floor with verified
  clearance. Optional Base Watch captures the fight through walls, and ambient
  zombies are cleared before its measured attackers spawn.
- The controlled watched two-versus-five fight ended with both companions at
  full health. Its early stair-threat observation check remains unresolved;
  this is not a claim of complete stair-combat acceptance.
- Supports Project Zomboid 42.22.2. Bridge protocol `42.22-isocompanion-31`
  and save schemas are unchanged; the rebuilt bridge carries matching release
  metadata.

## 0.27.17 - Supplies, returning survivors and stair defence

- Companions count food, water and clean dressings inside backpacks and nested
  medical kits. Those supplies now count toward Loadout, requests and restocking.
  Medical care uses the actual dressing from its container and distinguishes
  clean, dirty and bloody supplies.
- Survivors returning after an area unload keep their saved clothing and item
  identities. Written pages and custom notebook titles also survive restoration.
- Dwayne Stidham boards his own radio van and can talk from his seat. His clothes
  and binder survive leaving and returning to the area, without creating copies.
- Boxed-in companions defend against the nearest usable contact instead of first
  taking a blind escape step. Stalled retreat paths get another checked exit;
  companions respect each other's destinations, and sustained withdrawal releases
  the shared guard post. Native attacks and ordinary damage remain authoritative.
- Three live two-versus-four stair fights passed with both guards at full health,
  no bites and no guard steps onto the stairs. Broader downstairs zombie approach
  remains under investigation.
- Supports Project Zomboid 42.22.2. Bridge protocol `42.22-isocompanion-31`
  and save schemas are unchanged; the rebuilt bridge carries matching release
  metadata.

## 0.27.16 - Fighting at the stair landing

- Guards can notice zombies climbing their connected stairs before the last
  step. The warning helps the group prepare; it never permits attacks through
  a floor or wall.
- Stair guards with enough melee reach cover both sides of a wide landing.
  Shorter weapons keep the closer formation. Guards ready their weapons for
  incoming climbers and keep enough checked footwork to use them.
  Fit guards at a covered stair entrance no longer pay the generic
  indoor penalty for two frontal contacts. Flanks and personal emergencies
  still count. A zombie committed to another fit guard is shared pressure
  until it reaches body contact; the squad still sees the whole group.
  Clearly overwhelming numbers trigger withdrawal immediately;
  marginal pressure still needs a sustained decision.
- After repeated shoves or ineffective hits against one standing attacker,
  guards can make room on level ground. The other guards clear the setback,
  and blocked positions are refused. Several approaching zombies keep the
  choke closed; personal emergencies still take priority.
- A companion behind the fighter no longer prevents a forward melee swing
  when safely outside the weapon's native arc. Front-facing bystanders and
  firearm lanes keep their protection.
- A previously observed climber that still targets a companion can retry its
  native pursuit after becoming stuck below the landing. No extra world scan,
  teleport or scripted damage is used.
- Supports Project Zomboid 42.22.2. Bridge protocol `42.22-isocompanion-31`
  and save schemas are unchanged; the rebuilt bridge carries matching release
  metadata.

## 0.27.15 - Guard the doorway

- Aim "Guard here" at a doorway or the top landing of stairs to hold that
  entrance. Guards face the approach and keep their positions instead of
  starting a patrol.
- Guards sharing the post line up on its protected side. The first holds the
  entrance, the second stands behind, and additional guards stay farther back.
  Doorway orders remember which side to protect after saving and loading.
- If the squad keeps calling for a withdrawal, the whole post falls back
  toward you. Personal emergencies and an attack already in progress still
  take priority. Guarding ordinary ground keeps its usual patrol.
- Supports Project Zomboid 42.22.2. Bridge protocol `42.22-isocompanion-31`
  and save schemas are unchanged; the rebuilt bridge carries matching release
  metadata.

## 0.27.14 - Holding the stairs

- Companions no longer step onto a staircase to fight. They meet a zombie at
  the top landing or at the foot, never on the steps, and never back away or
  dodge onto the stairs.
- A zombie knocked down on the steps is left there rather than chased onto
  the stairs.
- When a companion at the top and a zombie on the top step trade blows
  without either landing, the companion steps back off the landing for a
  moment so the zombie comes up onto level ground.
- One companion now calls it when the group's plan changes: holding, giving
  ground, pulling out, more on the way, or a zombie on you that nobody can
  reach. At most one call every few seconds per group; chatter settings and
  mute apply.
- Supports Project Zomboid 42.22.2. Bridge protocol `42.22-isocompanion-31`
  and save schemas are unchanged; the rebuilt bridge carries matching release
  metadata.

## 0.27.13 - Squads that fight together

- Companions in a group share out the zombies that can reach them. Every
  zombie gets one defender before any gets a second, a zombie on you or on a
  grabbed companion comes first, and a companion already fighting keeps its
  zombie.
- What each companion sees counts for the whole group, so a zombie only one
  of them can see still gets a defender.
- Only free, able companions count as backup. One that is grabbed, in a car,
  exhausted, down, unarmed and unwilling to fight, or already fighting its
  own zombie no longer makes the others braver; one on Stay or Guard backs up
  only fights near its spot.
- A fit companion holds two zombies at once and a worn one holds one;
  Weapons Free adds one and Ranged Support takes one away. A group stands and
  fights while the zombies within reach fit that, gives ground when they do
  not, and pulls out when far more are on the way. Zombies still coming count
  more the sooner they will arrive.
- A group's choice to fight or give ground holds for a moment instead of
  flipping back and forth, and a companion whose zombie the group has covered
  may step in even with a second one near.
- The full test gate now runs the combat coordination checks. A new live
  stair probe records how fights on stairs go; stair tactics follow later.
- Supports Project Zomboid 42.22.2. Bridge protocol `42.22-isocompanion-31`
  and save schemas are unchanged; the rebuilt bridge carries matching release
  metadata.

## 0.27.12 - Useful loot and easier conversations

- Scavenging checks every compartment, including freezers, and one level
  inside bags. Companions take up to six useful items per rummage, meeting
  their own needs first and keeping a safe margin below their carrying limit.
- Loot reactions happen once per haul, about the best verified find.
  Returning followers put extra supplies into marked storage when you stop.
  Full or inaccessible storage keeps cargo pending through save/reload,
  with a three-minute retry and a manual Retry on Status.
- Send-home trips and field orders finish putting supplies away again when a
  shelf is full or missing: those items stay carried and the trip closes,
  instead of waiting forever.
- An item whose transfer could not be verified is no longer skipped forever.
  It can be looted again once it sits in one container and the companion who
  tried does not also carry it. An error while ending a haul is contained.
- The Status invitation now asks an independent survivor to join with one
  click. Household invitations use the same joining rules as Talk.
- Talk puts conversation choices first, relationship progress next, and
  the remaining companion details below them.
- Supports Project Zomboid 42.22.2. Bridge protocol `42.22-isocompanion-31`
  and save schemas are unchanged; the rebuilt bridge carries matching release metadata.

## 0.27.11 - Bathroom routines and companion conversations

- Companions remove pants and underwear before using a toilet, then put the
  same clothes back on. Shirts, shoes and bags stay worn.
- Showers require stepping inside before washing, with normal collision and
  navigation checks. Equipment changes finish before entering.
- Shared native clothing handling restores available gear after interruptions
  and preserves the original outfit during save capture. Missing or replaced
  items are respected.
- Fixed Talk requests timing out when a companion stopped just outside
  speaking range. Conversation approaches now account for the tile centre
  and stopping distance.
- Toilet breaks also take off skinny trousers, long johns and shorts. A
  broken garment that cannot be put back on stays worn, and the break goes
  ahead instead of retrying the same toilet every 30 seconds.
- A borrowed crowbar is released when its borrower dies or is dismissed, or
  when the player takes it from them. It no longer stays reserved forever,
  out of reach of camp sorting and other companions.
- A former medic whose medical shelf was removed keeps the first aid kit as
  ordinary gear instead of retrying the return every three minutes.
- The project gate parses again under Windows PowerShell 5.1.
- Recorded live toilet, shower and all ten Talk prompt checks. Save schemas
  and bridge protocol `42.22-isocompanion-31` are unchanged; the rebuilt bridge
  updates release metadata.

## 0.27.10 - Farm supplies and reliable care

- Added marked Milk barrels for native fluid delivery. Farmers keep cow and
  sheep milk separate, continue across partly filled barrels, and return the
  original borrowed container. Full or inaccessible storage preserves cargo
  for retry.
- Added manure collection for marked composters and Manure storage. Farmers
  use native collection and transfers, with overflow storage when composters
  are full and later recovery when space becomes available.
- Medics pack and retain a first aid kit with clean dressings and a splint,
  then use those actual supplies for treatment. Personal equipment keeps its
  existing ownership.
- Farmers soothe stressed chickens, cattle and sheep with the native petting
  action, releasing movement and restoring their held equipment afterward.
- Fixed crop and animal work starving each other's scans and productive jobs
  losing priority to optional scavenging. Urgent care takes priority over
  routine trough top-ups; feed refills can finish when another whole bag will
  not fit and the trough already has enough food.
- Hardened native water fills against carrying limits, milk approaches and
  receipts, borrowed-supply returns, worker rest handoffs and low-fence routes.
- Fixed overhead names snapping vertically during camera panning when nearby
  names crossed a screen-grid boundary. Names now separate only when their
  actual text bounds overlap, independently in each view.
- Recorded a three-day mixed-farm run, save/reload inspection and focused
  native-action checks. See the farm validation reports for results and limits.
- Bridge protocol `42.22-isocompanion-31` is unchanged. The rebuilt bridge
  updates release metadata only; ship it with the Lua changes.

## 0.27.9 - Camp sheep care

- Added Collect fuel expeditions by car. Choose a known gas station on the map
  or use the nearest known station, bring permitted empty or partly filled cans,
  top up the car and return filled cans to Tools or General storage. Full loads
  respect filled-can weight and trunk capacity; car-only trips are also available.
- Fuel crews can connect, refuel and start a suitable generator already at an
  unpowered station. They restore its original running and connection state
  before leaving. Pumped fuel, car fuel, generator use and stored cargo have
  separate receipts; blocked preparation and delivery retain automatic and manual retry.
- Fuel recovery preserves reservations and unfinished transfers when a hauler is
  unloaded. Ended trips cannot complete stale actions, and borrowed-can returns
  pause for retry only after an actual blocker.
- Farmers feed and water ewes, rams and lambs of all three vanilla breeds,
  sharing existing pasture care with chickens and cattle. The whole enclosure
  stays within 30 tiles of camp; sheep pastures support up to 1,024 tiles.
- Healthy mature sheep are sheared in daylight once fleece reaches 80% of its
  native maximum. Manual shears are preferred, with charged electric shears as
  a fallback. Native animations, stress, wear, battery use and XP are retained.
- Each native fleece debit is matched to its real raw-wool drop. Farmers gather
  safe batches, deliver to Crafting then General storage, and return borrowed
  shears. Full storage stops new cutting and preserves existing cargo for retry.
  The Base view separates collected, carried and stored wool.
- Ewe milking uses SheepMilk, the existing daily/multiple-load workflow and a
  reserve for nursing lambs. SheepMilk and CowMilk remain separate through
  delivery and reload. Missing or ambiguous output is never recreated.
- Existing farm claims, bounded scans and receipts handle sheep work; no new
  background service, role, area or storage category is added.
- Markus carries an M1911 with five magazines per fresh taxi visit, using native
  reloads without replenishing ammunition on retry or reload. Fixed seated aim
  being cleared by local input, missing vehicle attack collisions and muzzle
  alignment. Gunfire uses the weapon's native sound and verified ammunition use.
  Bridge protocol `42.22-isocompanion-31` is unchanged; ship the rebuilt bridge
  together with the Lua changes.

## 0.27.8 - Camp cattle care

- Chicken and cattle pens may extend up to 30 tiles beyond camp, matching crop,
  woodcutting and burial work. The whole enclosure must remain in reach; native
  milking sides, hutch work and interrupted milk recovery use the same boundary.
- Farmers supply cattle feed and water in vanilla camp pastures, including
  mixed chicken/cattle pens. Human food stays out of automatic cattle donations.
- Cattle pastures support up to 1,024 tiles through the existing bounded farm
  scan. Large trough jobs yield after two donor trips and continue on a later audit.
- Added native milking with exact borrowed-container receipts, daily limits,
  stress checks and a measured reserve for calves. One daily job supports
  several delivery trips. Cattle care and milking are enabled by default.
- Delivery prefers Fresh food, then Regular food with space. Full storage pauses
  work; urgent milk can remain protected in its Farming source. Retry is automatic
  after three minutes and manual Retry remains available. Reload reconciles actual
  item ownership and fluid amounts without replaying transfers.
- Protected farm vessels stay out of hydration refills. Pending milk loans use
  the existing exact-ID inventory save path, and delivery clears receipt pointers
  before ledger compaction. Native adjacent-square access prevents the Farmer
  chasing an unreachable point inside the cow's collision body.
- Chicken defaults, roles and storage categories remain unchanged. Native
  bridge protocol `42.22-isocompanion-31` is unchanged; the 0.27.8 bridge rebuild
  updates release metadata only.

## 0.27.7 - Camp chicken care

- Farmers care for chickens in vanilla animal zones wholly inside camp. They
  refill separate feed and water troughs, collect unfertilised eggs, open
  hutches after dawn, close them at night once all known birds are sheltered,
  and clean dirty floors and nests with borrowed supplies.
- Work uses native companion animations and actions, marked farming supplies,
  exact item receipts and permitted food storage. Unmarked stock and Strange
  Folk animals stay protected; incomplete searches remain pending.
- Bounded chicken audits share the existing farming lane with crop work.
  The Base view explains missing devices or supplies, and verified failures
  pause before retrying. No additional background service is introduced.
- Night closing includes nesting hens and retains known bird identities across
  reloads. Missing birds keep the door open; grace expiry cannot lock them out.
  Door jobs take priority over optional downtime and safely settle daytime work.
- Flock targets, feed-horizon admission and culling exclusions have automated
  coverage. Breeding management remains disabled pending native evidence.
  Culling has no active kill/butcher path; fertilised eggs are left alone.
- Native watering, feeding, exact egg delivery and hutch cleaning passed in
  cloned saves. Three native close/open/unaided-exit cycles passed with the same
  healthy birds, using an accelerated calendar. Results and remaining checks
  are in `docs/animal-native-probe-2026-11-09.md`.
- Chicken work is implemented in Lua. Bridge protocol remains
  `42.22-isocompanion-31`; the unchanged native code carries 0.27.7 metadata.

## 0.27.6 - Faster expedition preparation

- Expedition packing limits optional stashing and supply top-ups, keeping
  remaining gear with its owner and showing what was deferred. Required tools
  and cargo-capacity checks still apply before departure.
- Companions finish eligible deposits at the current shelf before choosing
  another route, and prefer lighter drinking containers when gathering supplies.
- Scavenging scores supplies in short time slices and resumes at the next
  item. Partly searched containers stay pending rather than being treated as empty.
- Expedition passengers wait for the driver to unlock their door instead of
  exhausting boarding retries. Failed engine starts use the existing bounded
  five-minute recovery before the crew gives up the car.
- Update the private live harness for 42.22.2 and retain the expedition, cargo
  and camp measurements. Camp decision spikes and doorway delays remain under
  investigation; returning cargo and storing it remain separate steps.
- Targets Project Zomboid 42.22.2 with unchanged bridge protocol
  `42.22-isocompanion-31`. The rebuilt bridge carries the 0.27.6 release metadata.

## 0.27.5 - Getting to know your survivors

- Update the standalone bridge for Project Zomboid 42.22.2 and protocol
  `42.22-isocompanion-31`. Native world-object and combat hit lists now use
  the game's standard Java collections. Lua/native runtime checks and the
  real-game tests target 42.22.2 and its bundled Java 25 runtime.
  Sheet-rope actions use the new shared climb entry points and retain native
  ownership through the renamed climb states.
  Area selection uses the native building tool after world scripts load,
  avoiding a failed server-script request during client menu startup.

- EMMA recognizes more ways of saying you are not okay, and asks directly
  when she is unsure. Self put-down replies respect negation and context. Storage
  questions recognize medicine and swapped letters, and more conversation
  topics now have working replies and follow-ups.
- EMMA understands everyday answers to her direct question, such as "yeah",
  "kind of" or "nah, I'm fine", and never jokes right after asking it. Survival
  questions like "how do I not die in winter" keep their normal answers. She
  notices more warning signs, including self-harm in any tense, and more put-downs.
- When EMMA cannot place a sad or troubled message about you, she answers it
  warmly and points you to someone you trust, instead of a joke or a camp report.
  Game slang like "suicide run" and questions about your character stay ordinary.
- EMMA follows up on her own words: ask "what state?", "what illness?" or "what
  was that?" right after she mentions them. She stops repeating the same Knox file,
  answers how the infection spreads, takes "why do people bleed" as a question about
  bleeding, has a dry answer for anyone claiming to be governor, and understands
  more ways of asking about her previous operator.
- Hungry residents can ask for a supply run after a completed empty search.
  Passive episodes retain their recovery deadline while needs take priority.
- Sorting reports full storage even when shelves change during its search.
  Three consecutive changed searches pause for manual Retry instead of looping.
- Gifts suppress only the next matching meal or drink credit, allowing later
  shared meals to build trust normally.
- Household previews no longer change saved recruitment state. Hostile
  households stay out of the nearby Talk list, and stale gift panels close safely.
- A failed battery-powered terminal opening restores its verified charge;
  borrowed power cannot run building phones or physical reward searches.
- Camp sorting keeps its place when shelves change, and checks later shelves
  before returning to a large one. Changed, unmatched searches retry after
  three minutes instead of remaining stuck on "Haul scan pending".
- Floor sorting keeps ownership of its pickup animation through completion.
  Urgent interruptions release that exact pickup before another action starts.
- Hunger and thirst can pause passive mental episodes during base duty. The
  episode resumes against its original deadline after the companion eats or
  drinks; one-shot outbursts are interrupted rather than repeated.
- Critical-health and death logs now include actual needs, illness, fire and
  recent native damage reasons, helping distinguish deaths without wounds.
- Avoid a compatibility-adapter error when returning to the main menu or
  reloading Lua after the native bridge has already been cleared.
- Recover medical and county-calendar indexes for EMMA's own-player health,
  wounds, needs and infection readings, plus actual helicopter, utility and
  weather schedules. Seasonal dawn and dusk are available from every computer.
- Knox infection is disclosed once at login; a time estimate is only given when
  asked and supported by the actual mortality rule. Care pauses automatic
  notices and countdowns. Wound infection and false symptoms stay distinct.
- Forecasts now use the native day-offset API. The previous list lookup could
  describe weather from nine days ago as tomorrow's forecast.
- Keep the requested need or weather search when refreshing EMMA's readings.
  Sunrise wording and tolerated typos retain the right reading; a date alone
  no longer turns a supply question into a forecast.
- Unavailable health, calendar and weather records stay unknown. Infection
  warnings do not repeat when their native timestamp first becomes available,
  and repeating a medical answer cannot add a shout joke. Plain care replies
  keep the actual calendar dates.
- EMMA shares operator recognition and an explicit notebook across ordinary
  computers. World memory survives character death; short conversations remain
  local. Existing notes migrate once, with overflow retained on the old machine.
- Recover each ordinary computer once for fragments and memory tiers. Moved or
  reset machines never count twice; persona computers remain separate voices.
- Jump-start an unpowered computer with Electrical 2, a screwdriver and 5% of a
  real car battery. The foreground session lasts up to ten real minutes and
  supports EMMA without powering radio, building or background services.
- Shared-note deletion asks which notes to erase and requires fresh confirmation.
  Factory reset affects the current computer while preserving the shared mind.
- EMMA has broader conversational replies, slang and typo handling, two-question
  answers and 26 paged survival references. Follow-up questions also work across
  people, relationships, equipment, jobs, expeditions, radio and building controls.
- Replies establish the next subject: ask about a generator, its fuel, then where
  to find it. Current readings are checked again; unclear references ask for
  clarification. Instructions stay separate from confirmed actions.
- Distress and grief receive gentle replies across EMMA, locked conversations
  and persona computers. Care dialogue pauses jokes and story progress; its
  support notice appears once. A later check-in stores only a character timestamp.
- Self-worth disclosures such as "I don't matter" receive supportive replies
  in fresh conversations and after care follow-ups. Unclear statements now get
  neutral questions instead of agreement or claims that they were logged.
- Misunderstood messages can be recorded locally for improving the offline parser.
  This option starts enabled, stores at most 600 entries and excludes care
  conversations, saved notes and operator names. Nothing is uploaded.
- Talk shows named relationship stages, progress toward the next stage and
  recent reasons for change. The former Ally stage is now called Familiar.
- Offer food, drinking water or medical help without opening barter. Choose
  the exact supply to give; water clearly hands over the whole container.
  Helping a real need earns trust, with diminishing returns for repeat gifts.
- Ask household members about joining before they are eligible. Personal
  trust, household standing, contracts, trial periods and family obligations
  have separate, readable explanations. Recruitment thresholds are unchanged.
- Camp setup now says Establish camp here, and the barter confirmation says Trade.
- Rebuilt native bridge with 0.27.5 release metadata and protocol
  `42.22-isocompanion-31`; existing save schemas are unchanged.

## 0.27.4 - Caleb's vigil, radio watch and clearer feedback

- Meet Caleb Hensley, a grieving stranger gathering his family's bodies.
  Hear his story and witness an ending driven by native fire damage.
- Preserve his real corpse-hauling actions through the pickup animation,
  keep scene ownership separate from base-work cleanup, and retain progress
  across reloads without duplicating the family or restarting the fire.
- Stop adding weapon-impact sounds to companion shoves and stomps. Read
  each weapon's configured hit sound instead of a baseball-bat fallback,
  fixing the blunt hit heard when an unarmed Corey pushes a zombie.
- Assign a companion to Survivor radio watch on a powered camp computer with
  a mounted walkie-talkie. Four game hours of work gives a 35% chance to find
  a survivor, with an explicit invitation before they approach camp.
- Seat radio operators at a suitable chair with an animated desk action.
  Follow their progress on a moving spectrum, scrolling waterfall and operator
  log; display animation runs only while visible. Pauses preserve work already done.
- Replace the collapsed launcher with a rounded orange LF tab and attention
  badge. Review opens the relevant job or decision; Acknowledge hides its notice.
- Finish area marking with a left-click on the opposite corner, using the
  native placement cursor. Right-click or Escape cancels; invalid areas stay editable.
- Explain why work paused and how to recover. Keep quarantine pending when
  its area cannot be reached, permit indoor duty under watch, and require a
  current player confirmation before irreversible infection decisions.
- Open Strange Folk story choices from their Talk menu, including Corey,
  and retain the authored conversations through permitted doors and windows.
- Keep radio cancellation tied to its exact job, wait for keyboard release
  before completing a shift, and preserve the result across reloads. Separate
  infection decisions no longer conflict merely because neither has an executor.
- Keep an unfinished camp meal ahead of chores between bites, preventing radio
  operators from repeatedly sitting and standing instead of resuming after a break.
- Stop a stack trace in the console at the main menu when ZombieBuddy loads
  the bridge: the PZOptimizer adapter now checks the bridge before calling it.
- Retain bridge protocol `42.21-isocompanion-30` for Project Zomboid 42.21.0;
  ship the rebuilt bridge with 0.27.4 metadata. Existing save schemas are unchanged.

## 0.27.3 - First steps and safer survivor arrivals

- Follow a small First steps checklist on Status, with the current task beside
  the collapsed LF launcher. Steps follow actual recruitment, orders, camp,
  storage and job assignments; using a computer is an optional final step
  that stays on the card but not beside the launcher.
- Invite independent survivors from Talk. Count successful squad orders too,
  while rejected orders leave the checklist unchanged.
- Dismiss the card, turn Show tips off or use Show tips again in Mod Options.
  Reread tips under More > Support. Tip history follows the installation;
  existing camps skip the introductory checklist.
- Arrange an early independent survivor in fresh worlds, with bounded retries,
  cautious approach and a call-out. After calling out, they stay within about
  25 metres for up to two in-game hours, searching nearby containers, and walk
  back if you move away. Clear hidden, idle zombies once within 30 metres of
  the first arrival and 8 metres of later independent arrivals, as the sandbox
  tooltips now say. Preserve visible enemies and active fights; survivors
  remain vulnerable. Strange Folk scenes still clear walkers that are chasing
  someone, but never bandits or a corpse being dragged.
- Offer a short introduction on the first EMMA session, with commands suited
  to that computer. Space contextual hints apart and hold them during danger.
- Show Expeditions and Camp jobs hints beside the collapsed launcher even after
  the card is dismissed. A hint counts as seen only once it is on screen, and
  its tab keeps a dot until you visit it. Tab hints follow what you have done,
  even after many menus and panel refreshes.
- Correct old camp-menu directions in the quick-start text and Field Guide
  sources. Verify the first six steps in a cloned world with real zombies.
- Retain bridge protocol `42.21-isocompanion-30` for Project Zomboid 42.21.0;
  ship the rebuilt bridge with 0.27.3 release metadata. Existing save schemas
  are unchanged; first-meeting progress uses an optional world-save bucket.

## 0.27.2 - PZO compatibility and Strange Folk fixes

- Keep Ruth Ann gone after her departure, recover an interrupted ride, and
  place her letter only on her own body. Retain these fixes in existing saves.
- Let Bob, Gary, Ron and Dwayne respond to hostile players; withhold Bob's
  reward while hostile and preserve the Dads' verdict state on unrelated events.
- Finish quiet scene setup after a retry or reload, cap repeated setup failures,
  and prevent Hatcher's partial starting kit from being issued twice.
- Restrict Hershel to infection settings that leave time to find him, require
  a usable portable radio for Hatcher, and correct Dwayne's reading choices
  and standing position checks.

- Support PZO's launcher during standalone installation: keep its entry point
  and start Living Fellows through a Java agent.
- Preserve other launcher settings on update and uninstall, including
  installations switched from LF's older wrapper. Protect concurrent launcher
  edits if installation or removal is interrupted.
- Wait for the game thread before timing bridge startup, allowing PZO's setup
  screens to finish while retaining one LF bootstrap worker.
- Retain bridge protocol `42.21-isocompanion-30` for Project Zomboid 42.21.0;
  ship the matching rebuilt bridge with 0.27.2 release metadata. Existing save
  schemas are unchanged.

## 0.27.1 - Seven new Strange Folk and clearer orders

- Give clicked companions direct Talk, Follow, Stay and Retreat choices, with
  other actions grouped by person, squad or the object you clicked.
- Put Mark storage as... first inside Living Fellows when you right-click a
  container, with categories one level down and Unmark storage beside it.
- Group routine radio services, computer maintenance and map expedition planning.
  Keep pending radio replies and active map choices easy to reach.
- Keep native stair crossings moving instead of interrupting them for a window
  projected onto the wrong floor. Verify an ordinary companion walking both
  directions through the Rosewood firehouse stairs.
- Retain the exact actor, item and reviewed crew when a menu action is chosen,
  and keep popup construction lightweight without rebuilding full status panels.

- Meet seven new Strange Folk: Miss Liberty and her firecrackers, Hershel on
  his ninth day bitten, Gary and Ron's dad-joke feud, Dwayne's Gospel Hour on
  the radio, Bob Kenley in his gun store, Hatcher in the woods on 146.6 and
  Ruth Ann thumbing a ride home.
- Keep Hershel dead after any death, including a mercy; his body never rises.
- Start building encounters quiet: walkers out of sight are cleared and outside
  doors are closed, never locked, before anyone arrives.
- Let Bob take any gun store. Without sound front glass he has locked himself
  in, and the dead come at his door instead of the window.
- Walk Ruth Ann home from the car straight away instead of letting her stand
  beside it for up to a minute while a busy camp slows route planning.
- Read tomorrow's actual forecast for Hatcher and Velma instead of the date.
- Recognize doors and windows on the south and east walls of encounter houses.
- Verify all seven in cloned worlds with a live Strange Folk probe. The full
  core suite passes again after a maintenance test learned to count turns.
- Retain bridge protocol `42.21-isocompanion-30` for Project Zomboid 42.21.0;
  ship the rebuilt bridge with 0.27.1 release metadata. Existing save schemas
  are unchanged.

## 0.27.0 - Safe windows and navigation recovery

- Automatically enable an optional PZOptimizer adapter for the tested build,
  preserving native zombie attacks against LF people without changing global
  optimizer settings. Includes an Off setting and Support diagnostics.
- Prefer doors and stairs for routine travel. Open ordinary latched windows
  from indoors, and reserve automatic smashing for verified immediate danger.
- Require safe landings and verified onward and return routes for elevated
  window crossings, including crossings requested by native pathfinding.
- Recover from repeated window crossings without treating small shuffles as
  useful route progress. Preserve a checked inward retreat from a roof.
- Rejoin the same street around a parked-car obstruction instead of declaring
  no route when only the nearest road entry is blocked. Retain the exact
  blocker and routing failure in expedition diagnostics.
- Keep base hauling and sorting scans moving when earlier AI work has spent
  the frame allowance, while retaining small scan windows and item protections.
- Keep live combat evidence tied to each zombie's actual lifetime and retain
  native damage, defence, armour and miss outcomes.
- Ship matching Lua and native bridge protocol `42.21-isocompanion-30` for
  Project Zomboid 42.21.0. Existing save schemas are unchanged.

## 0.26.99 - Map-selected logging and town driving

- Select a logging rectangle on the explored world map for walking or driving
  expeditions. Review its bounds, route and hauling reach before departure;
  nearby automatic woodland selection remains available.
- Keep logging inside the selected area and within reach of the actual stopped
  car. Preserve selected areas and work progress across reloads.
- Keep road endpoints and blocker escapes attached to their current street,
  preventing detour shortcuts across buildings. Allow a wider checked verge
  for slow passing around staggered parked cars and roadside obstacles.
- Report obstacle positions and types from the same scan so replanning avoids
  the actual obstruction. Retain collision checks and bounded recovery.
- Let wood haulers approach a streamed-out car, with the leader escorting the
  final hauler when needed. Bound recall recovery and preserve exact cargo.
- Give verified camp wood deliveries the existing storage-navigation allowance.
  Keep collection, carried cargo and final storage delivery separate.
- Verify physical walking and driving deliveries in cloned worlds, including
  the firehouse town detour, stopped engine and return to solo kitchen view.
- Retain bridge protocol `42.21-isocompanion-29` for Project Zomboid 42.21.0;
  ship matching Lua and the rebuilt bridge with 0.26.99 release metadata.

## 0.26.98 - Expedition delivery and camp reliability

- Spread camp sorting searches across bounded work ticks to reduce repeated
  scans of marked storage, including when all menus are closed.
- Keep departure packing ahead of routine scavenging while preserving medical
  and survival priorities. Bound optional storage-route searches and retain
  supplies that cannot be safely put away.
- Improve expedition cargo-space checks, bag use and preparation feedback.
  Preserve food priorities and exact item ownership throughout preparation.
- Skip fully loaded woodland patches with no mature trees before departure.
  Keep unloaded woodland provisional and verify native trees after arrival.
- Let wood haulers finish the native trunk-unlock and exit sequence before
  loading. Reject exit tiles inside either the crew's car or another vehicle.
- Keep near-home vehicle detours small enough to retain the road destination,
  without shrinking existing hazard areas or bypassing native collision checks.
- Harden driving and parking clearance around slow terrain and roadside
  obstacles. Retain safe stopping and bounded recovery attempts.
- Resume ready expedition deliveries after casual sitting or reading; preserve
  sleep and active inventory transactions. Keep roadside cargo subject to the
  normal camp-reach, ownership and storage checks.
- Record native collection, delivery, camp-performance and exit-angle results
  separately from automated checks. Transition hitches and quiet firehouse
  reunion/solo-view acceptance still have documented limits.
- Retain bridge protocol `42.21-isocompanion-29` for Project Zomboid 42.21.0;
  ship matching Lua and the rebuilt bridge with 0.26.98 release metadata.

## 0.26.97 - Reliable expedition preparation and parking access

- Keep expedition packing moving when carried weight or carrying limits change
  during a storage walk or transfer animation. Recheck current supplies in
  bounded slices, preserve required gear and complete each transfer once.
- Prefer fresh food, then normal food, then emergency food when packing rations
  or collecting them from storage. Correct usable-bag counts and displayed loads.
- Try up to six nearby road connections when parked cars or obstacles block the
  nearest exit. Verify each complete corridor and use the chosen entry for driving.
- Choose an accessible installed passenger seat for expeditions and Send Home
  when another seat or door is unavailable. Recheck the seats at dispatch and
  keep the driver, other occupants and safe exits checked.
- Explain parking-boundary and road-access refusals. Keep unavailable parked cars
  visible for review, and prefer a fitting area when parking outlines overlap.
- Show preparation status before the crew starts walking to its car.
- Consolidate the routine project gate into five essential checks, removing
  duplicate tests and keeping deeper scenarios available on demand.
- Retain bridge protocol `42.21-isocompanion-29` for Project Zomboid 42.21.0;
  ship matching Lua and the rebuilt bridge with 0.26.97 release metadata.

## 0.26.96 - Expedition packing and equipment care

- Prepare expedition kits before walking or boarding: store spare stock, use
  suitable bags, keep essentials and reserve space for the return cargo.
- Show each crew member's preparation, real carrying limit, bag room and
  shortages. Blocked preparation retries automatically and has a manual Retry.
- Make gas masks and respirators manual equipment. Quietly remove automatically
  worn masks while preserving the exact mask, filter and remaining charge.
- Count hand-held bags when checking wood-expedition carrying space, and show
  the companion's Strength carrying limit in Loadout.
- Keep seated travellers in the selected car's Send Home review, and let a
  reviewed walking fallback depart on the first Send.
- Base all-clear replies on accepted combat actions, keep hostile humans in
  danger replies, and remember corpse outfits only after a completed study.
- Retain bridge protocol `42.21-isocompanion-29` for Project Zomboid 42.21.0;
  ship the matching Lua and rebuilt bridge with 0.26.96 release metadata.

## 0.26.95 - Send companions home and deeper dialogue

- Add 650 voice lines across camp alarms, Talk replies, body disposal and
  studying the dead, with more personality and mood variation.
- Let companions notice repeat alarms, darkness, poor visibility, injured
  residents, tiredness, uniforms and the day's hauling count.
- Remember studied outfit groups and hauling counts per camp and game day,
  while retaining the existing speech chances, cooldowns and quiet work.
- Send up to four followers home on foot or by car from their quick orders or
  the Squad tab. Review the crew, leader, route and parking before sending them.
- Follow their trip in the companion view, with a trip card and a nearby recall.
  At camp, preserve their exact supplies and queue normal base cleanup and restock.
- Use equipped two-way radios to request Come back, Hold, Status or Push on.
  Wait for the leader's received reply before the trip changes.
- Save the whole crew before closing a distant companion view. Restore them
  when camp enters your loaded area, keeping the solo player and rendering intact.
- Stop and save the return car before closing its view. Unload verified trunk
  cargo from marked parking; roadside cargo stays pending until the car is parked.
- Preserve carried return cargo through saves during unloading, and keep workers
  focused on their selected storage while checking access and available space.
- Keep newly restored companions recoverable if their square unloads before
  their first normal update.
- Give recovering expedition routes time to finish searching before retrying.
- Ship the matching Lua and rebuilt native bridge with protocol
  `42.21-isocompanion-29` for Project Zomboid 42.21.0.

## 0.26.94 - Computer conversations and polish

- Keep camp computer follow-ups tied to the conversation you actually had,
  without repeating lines after loading an older save.
- Let unusual computer conversations leave a small impression: occasional
  companion remarks and a later word from EMMA at camp. Show nearby remarks
  in the terminal transcript, and retain missed opportunities while crew are busy.
- Keep the Recovery Log's completion target unchanged, with a quiet hint
  after these encounters. Most computers wait for a password. A very few just wait.
- Show battery backup and its remaining charge in EMMA's power report.
- Wrap full-screen conversations once, using the actual text width.
- Retain native bridge protocol `42.21-isocompanion-27` and existing save compatibility.

## 0.26.93 - Camp performance and companion supplies

- Spread camp supply searches across short, shared work slices. Check food and
  water storage first, retain search progress and reuse verified supplies so
  large camps do not repeat expensive storage searches for every companion.
- Collect only logs when cutting trees; leave twigs and branches on the ground.
- Restore normal stamina recovery while sleeping, standing and during eligible walking,
  preserving the effects of tiredness, fitness, load and running.
- Start eating at 70% hunger. Let companions on base duty finish a meal until
  hunger is below 30%, using additional food items when needed. Keep combat
  interruptions and travel rules.
- Stop companions taking money and other surplus supplies from marked storage
  only to put them straight back. Needed supplies and equipment upgrades remain available.
- Carry up to 20 matching items together when sorting shelves or floor piles,
  within the companion's carrying capacity. Keep each item's identity and properties.
- Preserve stack cargo through interruptions and reloads, and return the whole
  remaining stack when work is cancelled or storage fills up.
- Leave protected reserve stock outside sorting batches so another worker can
  still select the remaining available items.
- Say "some money" when finding cash.
- Ship the matching rebuilt native bridge; retain protocol
  `42.21-isocompanion-27` and existing save formats.

## 0.26.92 - Computer and companion fixes

- Use meters for companion distances, travel estimates and directions, with
  every existing range preserved.
- Keep EMMA's explanations in character. Old files read as local records,
  and computer recovery screens use plain hours and minutes.
- Show internal telephone searches as a percentage of the bounded search.
- Fix silent internal phones and allow answering between rings. Buildings
  without a phone offer another recovery method with the correct input prompt.
- Accept correct passwords near the end of a crack, keep radio recovery at
  03:00 after quiet nights, and fix numbered USER2 options and missing drawers.
- Let companions use nearby food and water in emergencies. Stopped expedition
  crews use their own supplies; seated followers no longer delay everyone else.
- Let admitted supply errands finish within their search area. Keep normal
  defence available when the player's car is full, moving or too far to board.
- Keep computers open during existing bleeding, while new hits still interrupt.
- Keep native bridge protocol `42.21-isocompanion-27` and existing save formats.

## 0.26.90 - Computer recovery

- Add archive-based password recovery, a movement-warning lamp, slow cracking
  and physical hardware-reset alternatives. The original word puzzle remains.
- Give each computer a previous-owner welcome and verified supplies, with
  desk interlocks, manual release and crowbar recovery.
- Add 20 previous owners, failed-login records and companion hints.
- Add clickable UNDELETE file recovery, a physical reusable Larchfield manual
  and live code wheel, and a numbered EMMA argument with checked claims and memory.
- Preserve each tool's progress across reloads; give each a visible Electrical
  advantage and a specific spoken companion hint. Include a printable code wheel.
- Keep native bridge protocol `42.21-isocompanion-27`; the matched Lua and
  rebuilt native bridge belong together.
- Some recovery screens now ask you to step away from the keyboard. Their
  progress and real-world prerequisites remain checked across visits and reloads.
- Better recovery tools provide better supplies. The original owner's promised
  items remain present, with the additional reward physically placed once.
- Finish the Recovery Log to earn a named computer licence. It is a title,
  without a stat bonus; hardware reset and cracking do not count as puzzle wins.
- Paint password boards in fixed-width cells, keeping punctuation, hovered
  words and matching brackets aligned with their mouse targets.

## 0.26.88 - Expedition returns and companion-view cleanup

- Prefer safe fresh food, then durable meals; reserve insects, worms and
  condiments for emergencies. Routine meals start at 75% hunger. Followers wait
  for a 15-second stop before routine eating, drinking or nearby water refills.
- Withdraw from distant combat and run to board when the player enters a car,
  retaining immediate defence and emergency care.
- Restore companion gunshot audio through the weapon's native firing sound.
- Fix a native lighting crash when a companion view opens again after returning
  to solo play. Lighting-state allocation and retirement now wait for the lighting
  worker, without resetting the main player's world or lighting caches.
- Keep active expeditions in control of their cargo and route. Camp unloading
  and routine supply errands no longer interrupt travel; companions use carried
  food and water first. Emergency needs and medical routes retain priority.
- Remove animal-zone panels and SimpleStatus bars left behind by released LF
  views. Retained SimpleStatus hotkeys cannot reopen an obsolete companion bar.
- Built for Project Zomboid 42.21.0 with unchanged bridge protocol
  `42.21-isocompanion-27`; ship the matching Lua and rebuilt native bridge.

## 0.26.87 - EMMA building discovery

- Choose **Discover building** in Local services to survey the connected
  building across its floors. The radar, floor progress and equipment list
  share a responsive screen with keyboard and mouse controls.
- Discovery runs only on request while the computer is open, at 64–128 tiles
  per real second depending on Electrical skill. Closing pauses it for Resume;
  Abort ends the pass and keeps the equipment already found. On a camp, levels
  above the building's plan are checked quickly and stay hidden unless
  something answers there.
- Fridges, televisions, radios, other computers and building alarms appear as
  read-only finds. Controls and read-only finds each have a separate 256-row
  limit. Unloaded areas and limits are reported explicitly.
- Device commands retain building authorization and confirmation. Discovery
  adds quiet original UI sounds, an EMMA report and one Electrical XP award
  per building panel. Saved devices remain compatible with older saves.
- Built for Project Zomboid 42.21.0 with unchanged bridge protocol
  `42.21-isocompanion-27`; ship the matching Lua and bundled native bridge.

## 0.26.86 - Cleaning mixtures and companion movement hardening

- Companions reuse stored cleaning mixtures before preparing a bucket of
  5% bleach or Cleaning Liquid with water. Borrowed supplies return to their
  storage, interrupted transfers reconcile actual quantities, and undiluted
  cleaner remains a fallback. Soap bars are excluded; car washing still uses
  water only. Cleaner mixtures cannot enter drinking or other water jobs.
- Strengthens bed exits beside low tables, trying verified alternate floor
  positions while preserving the companion, inventory and furniture.
- Farmers retain and use their own watering can. A watering job named for that
  farmer reopens to the others if the farmer leaves duty or camp, dies or loses
  the can. Assigned camp work takes priority over optional shelving, but not
  over a nearby zombie, the camp alarm or a wound to dress. Precise interaction
  distances are respected.
- With furniture on both sides of a window or door, a barricade worker stands
  beside it or one tile back and reaches across. If there is nowhere to stand,
  the job pauses with a readable reason and retries. Routine shelving no longer
  takes a worker off a barricade or other work order.
- A worker lost while mixing no longer leaves a cleaning job that can never
  finish and that stops automatic cleaning for the whole camp.
- EMMA's expedition station is available only through Local services on a camp
  computer. Stale menus and map callbacks recheck the computer's location.
- Retains native aim during tactical movement, bounds forward-turn waits and
  fixes unconsumed movement inputs expiring during a slow frame. A late first
  step is collision checked and capped; explicit endpoint deadlines still hold.
- Combat-facing jitter remains partly unresolved. Final three 2-vs-3 trials
  had five of six companions survive and seven of nine zombies killed, with
  rapid target/movement handoffs still present. Automated passes do not certify
  this as clean live combat acceptance.
- Ships the rebuilt bridge with protocol `42.21-isocompanion-27` for Project
  Zomboid 42.21.0, so a 0.26.85 bridge is refused. Install its matching Lua and
  bridge together.
- See the [validation record](docs/validation-release-0.26.86.md) for completed
  cleaning, bed-exit and doorway checks, mixed combat results and remaining
  natural indoor routing limits.

## 0.26.85 - Reliable bed exits and closer Follow

- Companions clear the whole mattress before resuming work or Follow. Bedside
  tables, nearby beds and sleepers sharing an aisle are handled as obstacles.
  Blocked exits retry automatically, with safe alternate exits when available.
- Followers release a moving trail hold sooner and keep routing around walls
  and parked cars instead of treating a nearby spot across them as arrival.
- A blocked Follow route no longer starts opportunistic scavenging while the
  player is moving. Looting beside a settled leader stays available.
- Verified vehicle exits clear old formation holds. Outdoor followers use the
  native pathfinder for their first steps around the car they just left,
  avoiding a long stationary search beside the passenger door.
- Ships the rebuilt native bridge with protocol `42.21-isocompanion-26` for
  Project Zomboid 42.21.0. Install its matching Lua and bridge together.
- See the [validation record](docs/validation-release-0.26.85.md) for real
  firestation sleep/exit tests, three-passenger Follow tests and their limits.

## 0.26.84 - EMMA grid control and companion care

- Connect a spare radio-equipped computer to one of seven Knox Country
  substations, using a generator for the initial setup. The computer and its
  mounted hardware stay at the site; the bound controller then powers that
  computer itself.
- Crack each linked controller from a powered base computer. Every site needs
  its own three-to-five-day crack. Progress settles when you use a computer or
  contact EMMA, and the time since your last look only counts if the cracking
  computer still has power then, so keep the generator fuelled. Outages never
  delete finished progress. There is no background cracking service or idle
  computer survey.
- Losing a computer mid-job no longer locks a substation. A site being connected
  frees itself and its slot, and a lost crack can be resumed from another camp
  computer with its progress intact.
- EMMA reports heat warnings, breaker trips and crack milestones wherever you
  are, and reads out anything you missed at the next computer you use. A notice
  can no longer replace a Y/N question on the grid page.
- A camp computer near a substation keeps its usual screen and menu, and offers
  the connection from LARCH/GRID. Only yard computers and connected machines
  switch to the Knox Valley Power screen.
- If an interrupted save separates a grid lease from EMMA's records, she stands
  aside only until that lease runs out, then takes the controls back herself.
- LARCH/GRID appears under Local services on ordinary computers. Review site
  status, mark the next substation, and confirm grid starts and early stops.
  Heat permits 24 hours from cold, or 48 with Electrical 8. More online sites
  shorten full cooling from seven days to three; a tripped breaker must cool
  completely.
- Grid restoration uses native power, including its effect on unloaded fridge
  ageing. Other programs' power settings are respected, and temporary leases
  remain bounded if Living Fellows is removed.
- Adds an original Knox Valley Power terminal header, a grid reference file
  and live EMMA answers about substations, controller cracks and grid heat.
- Companions gain tiredness at half the previous rate. Sleep recovery, traits
  and sandbox multipliers retain their effects.
- Recognizes small clean-water and refillable containers beyond the usual
  bottle names. Drinking, restocking and surplus sorting prefer lighter
  containers, comparing their empty weight rather than their water load.
  Empty pots, mugs, cans, cleaning bottles and keepsakes keep their usual
  shelves and don't count as water gear; a saucepan stays a weapon.
- Exhausted boarding retries recover after a three-minute pause, a new Follow
  order or a changed parking position. Waiting companions stay with the car;
  failure reports now include the actual boarding reason.
- Weapon choices account for condition, relevant skill and available stamina.
  Ready firearms take priority over guns needing preparation; at close range,
  companions use a ready melee backup instead of stopping to reload or unjam.
- Firearms need real compatible ammunition and magazines. Empty or broken guns
  and stale inventory references no longer hide useful carried alternatives.
  Companions reload revolvers, shotguns and empty magazines from loose rounds,
  and expedition restocks recognize a gun's loose ammunition.
- Followers ready better carried weapons before combat, while base workers
  keep their usable tools. Explicit equipment choices remain respected until
  the player changes weapon priority, including group orders.
- Ordinary scavenging avoids unusable weapons, and surplus handling preserves
  a usable weapon even when broken or empty extras fill the loadout quota.
- Uses native bridge protocol `42.21-isocompanion-25` on Project Zomboid 42.21.0.
  The fatigue change lives in the bridge, so a stale copy is now refused instead
  of silently keeping the old rate. Ship the rebuilt bridge with the Lua changes.

## 0.26.82 - Reliable beds and backup sleep places

- Hospital beds, including those in Rosewood's firestation, are no longer
  rejected because their seating direction points to the wrong bed half.
- Companions prefer an available bed, then a deployed sleeping bag, then a
  sleep-capable couch. Ordinary chairs remain seats.
- Beds against upstairs boundaries use a safe foot-side entry, avoiding an
  animation that could carry a companion beyond the floor.
- Sleeping models line up with their mattresses, and flat sleeping bags keep
  the body above the floor. The adjustment clears when the companion gets up.
- Bed entry settles the actual rendered direction before the native bed state
  locks turning, preventing companions from sleeping across the mattress.
- Optional conversations wait while companions head to bed. Exhausted people
  also keep sleep priority between searches and door interactions.
- Backup choices reuse bounded discovery, refresh stale or occupied choices,
  and respect other couch occupants.
- Ships Lua and the rebuilt native bridge together, retaining protocol
  `42.21-isocompanion-24` for Project Zomboid 42.21.0 and existing save schemas.

## 0.26.81 - Quiet idle computers and cached building controls

- Closed computers stop nearby-floor surveys and idle battery polling. Mounted
  radios keep listening and restore from load/place events, including upstairs.
- House details and found devices are cached. Device discovery runs only while
  the computer is open, in steps of at most 16 loaded squares that yield to the
  frame budget. Commands still verify the selected physical device.
- Closing the terminal pauses security sensors and scheduled computer routines
  and silences its siren/PA. Reopening resumes monitoring.
- Idle UPS batteries retain their charge when the computer is reopened.
- Computer-service timing is included in support performance reports even when
  it is below the twelve slowest systems.
- Retains native bridge protocol `42.21-isocompanion-24` for Project Zomboid
  42.21.0. The native bridge binary and save schemas are unchanged.

## 0.26.80 - Working barricades and review fixes

- Open doors can be closed and boarded, and open windows follow the game's
  normal boarding rules. They no longer send workers into repeated retries.
- Disabling or removing barricade maintenance stops its worker and clears the
  associated job. Separate player plans stay in place. Failed cleanup keeps
  the job and mark available for another attempt.
- Cancelled or reassigned jobs cannot keep placing planks through an old work
  order. Temporary interruptions also retain that order's fetch deadline,
  instead of allowing a stuck worker to restart it indefinitely.
- Saves discard old barricade jobs linked to disabled or removed maintenance
  marks. Existing saves and one-shot building orders remain supported.
- Companions can barricade again. Project Zomboid 42.21's own barricade action
  checks for a hammer with a name that no longer exists, so it refused every
  worker. Companions now use the same check with the correct name.
- "Maintain this barricade" now works. The job it queued recorded a position
  but not which window or door to board, so every worker gave up with "target
  unloaded". Saves holding one of those stuck jobs repair it on load, and the
  workers start over.
- Passable furniture, or a bush, on either side of a window no longer stops a
  worker boarding it. A clear side is still preferred.
- Workers now fetch a hammer, a plank and nails before walking to the window.
  They used to walk there first, then get called straight back whenever they
  set off for storage, until the job timed out.
- A worker now keeps that kit until the barricade is done, however heavily loaded,
  stands on the window's own tile to board it, and keeps the job instead of a
  second worker being sent to the same window after 45 seconds. "Remove this
  barricade" also stops at the right tile now.
- A worker no longer reports materials missing because another worker was using
  that shelf, or because the shelf was more than a few tiles from the window.
  Camp barricades with truly no materials say so, and resume once you stock them.
- A barricade job now tells a window or door that is too far away from one that
  is gone. A gone one stops pulling workers off other jobs and can be cancelled.
- EMMA understands "Double it.", "halve it.", "and, plus 2", "what did i ask u"
  and "go back to meds" again. 0.26.79 had stopped reading their punctuation
  and short forms.
- Companions still save when a mounted computer part cannot be recorded. A radio
  stuck on a scan channel now gets its old channel back even if the handset
  refuses it, so it no longer blocks moving the computer or removing the radio.
- One bed takes one companion, whichever of its tiles they found first, and
  nobody climbs into a bed someone is already lying on. This includes double
  beds for now.
- The art gallery's decorative brick bed no longer counts as a bed. A worker
  walking through a camp with no free bed also searches less often.
- Shelf artwork also updates when a companion eats, drinks or borrows building
  materials straight from a shelf.
- Retains native bridge protocol `42.21-isocompanion-24` for Project Zomboid
  42.21.0. The bridge binary is unchanged, and save data stays compatible.

## 0.26.79 - Bed sleep and shelf visuals

- Companions recognize native mattress beds, including bunk beds, that have
  no chair-seating positions. Blocked, occupied and damaged beds still need
  valid access before a companion can use them.
- Shelves and cabinets update their normal fill artwork when companions
  deposit or withdraw items. Inventory displays refresh after verified
  transfers and settled rollbacks, without repeating item transfers.
- Added focused native bed checks and longer natural observation runs. A
  35-minute run confirmed a saved companion choosing a bed and recovering
  tiredness without changed stats or orders; it did not test 100% exhaustion.
- A tired companion crossing stairs keeps its bed search instead of restarting
  it. EMMA follow-ups take signed and decimal numbers, "continue" respects an
  expired thread, and the first question after a long silence keeps its answer.
  Saving during a radio scan restores the listening channel, and a failed
  restore is retried.
- Retains native bridge protocol `42.21-isocompanion-24` for Project Zomboid
  42.21.0. The bridge binary and save schemas are unchanged.

## 0.26.78 - Computer polish and persistent companion needs

- Companion tiredness and stamina survive saving and loading. Older saves
  remain supported; values omitted by earlier versions cannot be recovered.
- Computer upgrades find parts and tools in crowded inventories and nested
  bags. Missing-material messages show readable names and the remaining amount.
- Password recovery text and clickable words use measured glyph widths,
  keeping them aligned at different resolutions. Hovered words and matching
  bracket groups gain bold emphasis.
- Added terminal click feedback and a login sound after a correct password.
  The generic Local Business logo now preserves its lettering and matches the
  computer's screen colour.
- The Camp report menu appears only while the computer is inside camp.
- Accepted car-wash orders no longer disappear as completed when their supply
  search fails. They show the blocker and retry every three minutes, returning
  borrowed containers before pausing. Tire-pump preparation uses the same safe
  retry policy; uncertain native actions keep their existing recovery rules.
- Retains native bridge protocol `42.21-isocompanion-24` for Project Zomboid
  42.21.0. The bridge binary and save schema are unchanged.

## 0.26.76 - EMMA conversations and companion hardening

- EMMA understands more follow-ups about people, supplies and recent topics.
  Briefly closing and reopening the same computer keeps the conversation's
  subject; saved notes remain separate from temporary conversation memory.
- Added 38 operating-help topics and 18 conversation subjects, plus more jokes,
  stories and poems. Ask for more detail, return to an earlier topic, or ask
  about a companion's current stamina, tiredness, mood and skills.
- Ambiguous names prompt a choice. Follow-ups recheck current records and
  storage rather than repeating old counts or reusing action confirmations.
- Combat approaches retain a flank already proved safe when the shared path
  budget runs out, instead of falling back to a route into another fighter.
- Bed searches keep their progress as workers move. Idle workers let an
  unfinished search complete before taking another job, and bed-only checks
  skip unrelated washing, repair and inventory surveys.
- Expanded native combat checks cover two companions against three to five
  zombies, tired crews, short weapons, multi-hit settings and incoming damage.
  A fresh-companion mattress-alignment case remains unresolved; the existing
  companion's native sleep control passes. These changes do not claim a
  general increase in combat effectiveness.
- Retains native bridge protocol `42.21-isocompanion-24` for Project Zomboid
  42.21.0. The bridge binary and save schema are unchanged.

## 0.26.75 - Radio desk and reliable bed sleep

- Long computer records and live replies wrap inside the transcript pane,
  with a clear gap before the menu divider, after resizing or changing focus.
- Reworked the EMMA Camp System logo with a clearer shelter/radio emblem and
  larger, cleaner lettering. One neutral mark matches every screen colour,
  including purple, with more header space at normal resolutions.
- Computers start with an animated Larchfield BIOS logo, matched to their
  screen colour, before the memory test and EMMA. Enter skips the sequence.
- Replaced access records and operator changes close stale computer sessions
  without overwriting newer notes. Radio cleanup errors release the keyboard.
- Invalid saved hardware values preserve mounted parts and block unsafe
  transfers. Failed channel restoration stays retryable and pauses computer
  pickup, replacement scans and factory reset until it succeeds.
- Tired companions can leave passive chairs, and exhausted companions pause
  sitting, reading or listening to seek an available bed. Bed entry accepts
  clear bedside floor in cramped bedrooms without requiring a spawn-sized
  open area. Native get-up, occupancy and danger checks remain in force.
- Double-bed sleep accepts either native pillow lane on the same mattress,
  preventing valid bed entry from being rejected and replaced by reading.
- Mount a walkie-talkie to unlock LARCH/WAVE: a CRT radio desk with animated
  reception bars, waveform and signal views, native presets, volume and mic
  controls, a channel scanner and a local reception notebook. Team reports,
  recall and Marcus booking use the existing checked station requests.
- Radio commands handle power loss and removed hardware without errors.
  Changing mounted hardware restores a scan's previous listening channel
  before saving or transferring the handset.
- An invalid tuning request leaves an active scan running on its current
  frequency instead of cancelling it.
- Includes the rebuilt native bridge at protocol `42.21-isocompanion-24`
  for Project Zomboid 42.21.0. No save schema change.

## 0.26.74 - Map-selected expeditions

- Six more computer logos cover the Art Gallery of Louisville, Home Sweet
  Gnome, Circuital Healing, Irvington Speedway, Sunset Pines and Roxy's Roller
  Rink. Seven staff archives add 28 entries, including Speedway gate security;
  six business cards and eight outbreak fragments expand EMMA's library.
- Ask EMMA to `factory reset` the current computer. After Y/N confirmation it
  reboots with clean EMMA branding and an empty personal directory, clearing
  the old owner's files, your notes and conversation memory. Mounted hardware,
  screen colour and access protections stay intact.
- Six more computer identities cover Brooks Public Library, Louisville Police,
  Upscale Mobility, E.P. Tools, Brott Cattle Farm and BeefChunk Jerky Co., with
  matching CRT colours and 24 original staff entries. Six business references
  and ten uneasy outbreak fragments expand EMMA's local files.
- Every Living Fellows person has a consistent, soft speech colour that stays
  with them through recruitment and reloads. Choose **White text** under
  Options > Mods > Living Fellows if you prefer. Name tags keep their colours.
- Removed the extra empty black row above companion dialogue. Speech bubbles
  move above name tags without inserting blank text or changing their font.
- Fixed follow-car occupants catching up by teleport when the player exits
  another car after leaving their area. Recovery stays at their own car, waits
  for a safe stopped exit, and preserves the driver's car assignment.
- Sleeping companions no longer speak needs comments or other dialogue.
  Entering sleep clears existing speech bubbles and blocks native chat and
  nickname replies too. Still-current needs can be voiced after waking.
- Companions use the game's lying-down sleep animation on supported beds,
  returning to the awake pose before getting up. Furniture-pose cots keep their
  supported rest animation.
- Choose expedition destinations on the world map, from the companion planner
  or an EMMA station. Walking reaches known targets within 1,000 tiles; driving
  reaches 5,000. Visited terrain and areas revealed by maps count as known.
- Select buildings, fishing banks or a woodland work area. Manual logging
  stays in the chosen area; automatic discovery retains its existing limits.
- Keep destination pins when editing the crew or travel mode, and review
  again before departure. Add 12- and 24-hour turn-home choices.
- Uses native bridge protocol `42.21-isocompanion-24` for Project Zomboid
  42.21.0. Manual-target missions use expedition save schema 8; older saves remain readable.

## 0.26.73 - Follower rest and companion needs

- The companion Status tab shows live Stamina and Tiredness percentages directly
  below Thirst.
- Followers take shorter indoor sitting breaks after a sustained pause, with
  a three-minute repeat cooldown, and stand when the leader starts walking.
  While following, floor rests require low stamina rather than tiredness alone.
  Stamina recovery stays available, and camp sleep and passenger reading retain
  their timing. Support reports now include rest timers, fatigue and stamina.
- Uses native bridge protocol `42.21-isocompanion-24` for Project Zomboid
  42.21.0. No native bridge or save schema change.

## 0.26.72 - EMMA building controls and expedition stations

- Fixed the taxi menu appearing on televisions, which share Zomboid's Radio
  item class. Pickup options require a usable two-way handset; televisions
  cannot supply a terminal's mounted radio either.
- Reduced computer text one step and tightened menu spacing when needed so
  the fifth home shortcut stays visible above the input area.
- Expanded EMMA with 104 additional local reference files, bringing the county
  and EMMA collection to 120. New topics cover towns, broadcasters, businesses,
  the Knox Event and station help. Categories, related-file follow-ups and
  calendar checks keep the archive useful without revealing later reports.
- Added 24 conversation subjects and more jokes, poems and stories.
  Lore questions keep live item counts and companion names distinct, recognise
  broadcaster acronyms and conservative typos, and never claim a current
  survey of a distant town. Fixed file text overlapping the sidebar after a
  focus change, and kept archive choices visible in shorter views.
- Added eighteen transparent terminal logos for local firms and services, matched
  to the screen palette. Another 44 owners contribute 176 personal entries,
  bringing the collection to 516 files across 129 saved identities. Literal
  business names such as U-Store It survive chat shorthand without taking
  over live inventory questions. Complete names such as Lenny's Car Repair
  remain distinct from companions; County is no longer corrected to count.
- Added an Outbreak fragments section with sixteen dated, unverified accounts.
  Darker personal files explore missing people, compromised officials and
  unexplained details during the outbreak, with original wording and no
  definitive new explanation for the infection.
- Connect computers to local building controls with separate security,
  fitted door and garage motors, lighting groups, sensors, alarms, PA speakers
  and opt-in routines. LF's lighting and generator circuits need no other mod.
- Mount a real walkie-talkie to make an expedition station: review and launch
  missions, request radio reports, recall the crew and book Marcus. The larger
  radio attachment bolts to the monitor's right bezel.
- Fit removable car batteries for PC backup power and remote generator starting.
  Companions can start, stop and repair generators through native actions.
  Installed parts keep their original identities through furniture moves,
  pickup breakage, removal and a full save/reload.
- Computer password recovery keeps attempts, feedback and lockout time visible.
  Long EMMA replies open at their beginning and retain your reading position
  while text arrives, the window resizes or you page through the conversation.
- EMMA explains blocked work in plain language and distinguishes automatic
  retries from work needing attention. Interrupted floor pickups retry after
  a pause; unconfirmed item transfers stay protected from duplicate effects.
- Ship Lua and the rebuilt native bridge together using protocol
  `42.21-isocompanion-24`, for Project Zomboid 42.21.0 single-player.
- Automated checks and native hardware, power and save/reload scenarios pass.
  Expedition solo-view lighting crashes and driving parking/reunion failures
  remain unresolved. Individual fridge isolation is not included. See the
  [validation record](docs/validation-computer-controls.md).

## 0.26.71 - EMMA computers, A-Life compatibility and combat recovery

- Companions can spend a short break reading local files at an accessible,
  powered, unlocked camp computer. They share one user per machine, give way
  when the player opens it, and stop for danger, orders or power loss. Camp
  routine policy and literacy still apply; player notes, sessions, inventories
  and password locks remain intact.
- Companions finish the native get-up animation before releasing a bed and
  restore normal collision afterward. Already-stranded companions, including
  saved standing positions inside a mattress, can step to a clear adjacent tile
  on the same floor without crossing walls or changing rooms.
- EMMA selects medics who are available for the named patient and checks again
  at confirmation, preventing an unrelated treatment from being reported as accepted.
- The Base tab refreshes infection-crisis details and choices when they change,
  while routine health and hunger updates keep the existing controls in place.

- EMMA terminals fill the player view with centred content, an opaque background and much larger text that scales with resolution. Menu/chat focus, immediate number shortcuts, a skippable 1993-style POST sequence and persistent green, sand, aqua or rare purple phosphor complete the display. Business logos retain their original colours; the catalog references stock artwork and adds custom camp and fallback emblems.
- Terminal text colours pair with each company's artwork, with aquamarine for Fossoil and rare purple kept as an exception. Logos share subdued CRT brightness, scanlines and consistent spacing; Fossoil uses a transparent boot logo instead of its station sign. Existing computers calibrate once without changing locks, files or notes.
- EMMA uses generated scanline glass behind its live text and an original 1993-style beige Larchfield CRT casing with a transparent screen opening. Its side vents, left power switch and right brightness/contrast wheels keep their shape as the frame scales, while controls remain inside the glass. Skin textures preload before first use, and text stays clear across all four phosphor colours.
- Computers play startup audio once per boot through the game's UI sound manager. It follows sound volume and stops when boot is skipped, the window closes or power fails.
- Calling Markus from a walkie-talkie plays the same recording once for a new accepted booking. Status checks and duplicate bookings stay silent; cancellation and world exit stop the call audio.

- Added LARCH/OS around EMMA: clickable numbered menus, 340 original entries across 85 previous owners, 16 county and EMMA files, and offline password recovery on 40% of new outside-camp computers. Locks and files travel with the computer; Electrical skill helps, a successful hack awards XP once, and failure pauses recovery for one game hour without rerolling the puzzle. Camp people and expedition records now require a computer inside camp.
- Fixed flashing base-area and storage tints when the menu refreshes. Marking previews and construction guides now follow the game's UI redraw cycle, and ordinary companion health, hunger and activity changes no longer rebuild Base tab.
- Added an optional Project A-Life 1.4.6 adapter for 42.21.0 single-player, with two-way combat discovery, protected firing lanes and native wound handling. Companions share your faction reputation; independent LF people keep their own relations.
- A-Life sees distinct LF identities while its player-state callbacks leave the main player's lifecycle and UI alone. Options can disable combat integration, and Support reports readiness or changed interfaces. See the [scope](docs/compatibility-project-alife.md) and [validation](docs/validation-project-alife.md); live scenarios are recorded separately from automated checks.

- Companions can find escape routes when a hostile Bandit is the only threat, including under Stealth orders or at low health. Escape safety accounts for humans and zombies together while keeping their threat classifications separate.
- Distant Bandits outside a companion's combat rules no longer repeatedly interrupt wound treatment. Nearby enemies, actual attacks and emergency orders still take priority.
- Human combat reloads empty firearms, clears jams and switches to a usable carried weapon when ammunition is unavailable. Hold Fire and close-range shove defense remain in effect.
- Human combat waits through native recoil and melee recovery without lowering the weapon or clearing its aim target. Firearms keep their own ballistic aim current between shots, and loaded targets keep their native skeleton available even when the player is looking elsewhere. Native accuracy, armour and damage still apply.
- Human melee closes inside the weapon's normal stance distance before swinging, rather than repeatedly missing from the outer acceptance tolerance.
- Cornered companions defend against close or actively attacking humans when no escape is available. Stealth still avoids distant passive contacts, and Hold Fire, firing lanes and territory limits still apply.
- Zombie classification skips native adapter ownership probes when Bandits and A-Life are absent. Native aiming also reuses cached class, method and field metadata instead of looking it up each frame.
- Added gameplay regressions for these cases, including bagged ammunition and moving threats. See the [validation record](docs/validation-human-combat-fixes.md) for verification and limits.
- Added EMMA, the camp computer. Right-click a powered desktop computer and choose Use computer to ask, in plain English, about people, wounds, skills, storage, stock shortages, jobs, alarms, power, weather, nearby zombies and expeditions. She can request medical care, queue refuelling or retry a blocked job after your Y/N confirmation. Cargo reports separate collection, carrying and final storage. She tolerates typos, follows up on questions and keeps notes. Everything runs offline from the save; camp records and requests need a computer inside camp. See [the camp computer](docs/camp-computer.md).
- The EMMA camp emblem now matches the screen's green, golden sand, aquamarine or purple phosphor.
- Completed the terminal logo catalogue with 195 distinct company, camp and sector identities. Transparent adaptations, readable dark ink and paired screen colours make the marks part of the CRT display; purple screens use matching monochrome artwork. Business assignment uses verified room, sign or advert data, with sector emblems for uncertain locations.
- Includes the Lua payload and native bridge protocol `42.21-isocompanion-24` for Project Zomboid 42.21.0. Install both from the same build.

## 0.26.69 - Bandits compatibility, companion shooting and storage controls

- Right-click a marked container and choose Base life → Unmark storage. Only its camp registration is removed; the container and items stay in place. Jobs still using it explain why removal must wait.
- Added optional Bandits2 core integration for 42.21.0 single-player. LF characters have distinct Bandits identities, appear in its derived targeting list and use the human-threat lane while preserving combat orders and household pursuit limits. Native player slots and each mod's actor ownership remain unchanged.
- Bandits' original damage models deliver wounds to the exact LF victim, preserving armor, timing and wound behavior. Its existing shared hostility and witness APIs handle retaliation. Options can disable combat integration; Support reports activation or missing interfaces.
- Hardened resets, late initialization and changing interfaces. Retired wrappers and callbacks cannot rejoin a new world, malformed lists and wounds fail safely, and stale hostility no longer triggers retreat. A bounded watchdog retries missing interfaces without replacing another mod's hooks.
- Human combat now carries protected bystanders into both ranged and melee lane checks, including neutral Bandits. Party protection reads the registry's record snapshot correctly.
- Fixed companion firearms using a human player's ballistic aim point or another character's muzzle context. Shots now supply the companion's own aim input to the original native collision, with scoped cleanup and unchanged hit rolls and damage. A released ballistic controller cannot be overwritten by an old shot's cleanup.
- Standing targets use native chest height for the physical aim ray, fixing further misses at walking zombies. This also works in ordinary LF combat with Bandits absent; prone targets keep low aim.
- Hold Fire also blocks shots at hostile humans and retains close shove defense. Native firearm dispatch checks the order again before starting an attack.
- Native removal immediately excludes an LF actor from Bandits lookup, targeting and damage, even before its registry and square references are cleared.
- Retired alias lookups cannot fall through another mod's default-player fallback. Retained damage hooks preserve fresh wrapper chains while refusing standalone LF wounds outside a current routing scope.
- See [compatibility details](docs/compatibility-bandits2.md) and the [validation record](docs/validation-bandits2.md) for completed checks and remaining live acceptance. No Bandits code is packaged and no save schema changes are required.
- Ships the matching Lua and rebuilt native bridge. Protocol remains `42.21-isocompanion-24`, targeting Project Zomboid 42.21.0. Full Bandits live acceptance and driving return safety remain open; the reported persistent isometric moonwalking has not been reproduced or fixed.

## 0.26.68 - Preserve live expedition path searches

- Expeditions allow an active ordered-move path search to finish within the existing thirty-second waypoint limit. The eight-second movement watchdog no longer repeatedly discards its search after the car parks. Ordinary movement stalls retain their existing recovery, and unrelated planners receive no exemption.
- Driving wood diagnostics record staged waypoints, path-search age, squad holds, car failures and crew health without advancing action ownership. Longer observation budgets leave the mission's return timer unchanged, and crew death fails the probe immediately. The private taxi probe can also book a pickup at the turn-test junction.
- Real-game driving tests collected and physically trunk-loaded the requested logs, but return acceptance still fails: a blocked route can leave the car behind, and a survival/medical interruption can unload the crew near zombies. These return-safety issues remain open. See the [driving investigation](docs/driving-expedition-investigation-0.26.67.md) for results and limits.
- The native bridge protocol remains `42.21-isocompanion-24`, targeting Project Zomboid 42.21.0. The matching bridge is rebuilt with version 0.26.68 metadata; native behavior and save schemas are unchanged. See the [validation record](docs/validation-0.26.68.md) for checks and live-test limits.

## 0.26.67 - Reliable wood delivery and expedition preparation

- Missing wood is released from the delivery ledger after a fresh, complete inspection, without crediting it as stored. Borrowed axes can then return and optional restocking and base duty can finish. Unreadable or partly scanned cargo remains pending, and moving a log between crew inventories, bags or the trunk cannot discard a live delivery through a stale location cache.
- Borrowed axes carried in a bag stage into the borrower's main inventory before the normal verified storage return. Full inventories, failed transfers and changed ownership pause the return while preserving the exact loan.
- Wood preparation, travel recall and chopping share the actual time-of-day policy: work starts at 06:00 and stops at 21:00 unless night work is enabled. Preparation revalidates living registered crew and the current leader after a handoff, preserving loans already acquired.
- Driving wood crews can shuttle heavy logs between their verified stopped car and nearby permitted storage under the same physical-capacity rules used in the woods. Distant storage requires safe walking capacity; crews unable to handle the home delivery path pause before departure.
- Store searches receive one bounded discovery allowance based on the selected building's footprint, floors and scan budget. Large stores have time to reveal distant shelves, with the ordinary search time, threats, cancellation and overall return deadline still enforced.
- The native bridge protocol remains `42.21-isocompanion-24`, targeting Project Zomboid 42.21.0. Ship the matching Lua payload and rebuilt bridge together. See [the work-order validation report](docs/validation-0.26.67.md) for LF-01 through LF-07 and test limits.

## 0.26.66 - Solo view recovery, base controls, Strange Folk and work voices

- Strange Folk can first appear on the second day, after 24 game hours. Encounter types are chosen randomly from eligible characters with suitable nearby sites, while each character's later unlock, the encounter cooldown and the saved uniqueness ledger remain in effect.
- The Base tab puts the selected companion's job controls first and storage management last. Scrolled checkboxes retain their content position, keeping policy labels together without overlap or blank gaps. Unnamed zones and expedition parking choices show readable area names and coordinates.
- Medical Check also recognizes companions found by the game's neighboring-square selection. It keeps the actual patient and native stand-up step, and distance hints use the companion's readable name instead of the native player name.
- Log Yards arrange real logs into aligned four-log stacks and fill partial stacks before starting the next tile in a row. Expedition deliveries use the same placement, and existing loaded stacks straighten when visited without replacing their items.
- Returning to solo view retires the companion's native lighting state, allowing the main player's sight to keep updating after the second view closes. Primary lighting and wall cutaways then refresh together. Return checks its view owner before teardown, and support diagnostics record retirement, refresh and timeout details.
- Wood deliveries now finish once their cargo is gone. A log you took from the trunk, a log left on a dead or dismissed companion, or a borrowed axe the borrower no longer carries no longer keeps the delivery open forever or blocks new wood expeditions after 32 trips. Cargo stays pending while a companion is still loading in or the trip car is out of reach, and nothing is ever replaced. Logs and axes from a finished delivery are ordinary items again for building, the log yard and later axe loans.
- Expeditions and work orders talk. Crews mark the car pulling away, the site, the woods, a tree down, a full trunk, the turn for home and why, the camp in sight and the haul put away, and two crew members trade a few words on the march, in the car, chopping, searching, fishing and at field and camp work. Residents speak when they take, finish or get stuck on a camp job. Lines are short and dry with a clean twin for every rough word; a party gap, per-speaker cooldowns, a quiet period and a chance roll keep it occasional, the chatter option stretches every gap, and danger or sleep silences it.
- The native bridge protocol remains `42.21-isocompanion-24`, targeting Project Zomboid 42.21.0. Install the matching Lua payload and rebuilt bridge together.

## 0.26.65 - Wood collection expeditions and Viewpoint compatibility

- Packages the tested wood collection expeditions, exact cargo tracking, automatic delivery retries and Viewpoint 3D name suppression from the current playtest build.
- Includes verified car-door approaches and bounded roadside turn recovery for the return journey. Walking and driving cargo delivery passed in cloned saves; the driving cargo test used an explicitly quiet work site.
- The native bridge protocol remains `42.21-isocompanion-24`, targeting Project Zomboid 42.21.0. Install the matching Lua payload and rebuilt bridge together.

## 0.26.64 - Automatic job retries and companion view fixes

- Collect wood expeditions walk or drive to nearby woodland, borrow a real axe from permitted camp supplies and bring physical logs home. Choose 1, 2, 4, 8, 12 or 24 logs, or Full load (at most 256 logs per round trip). Capacity, danger, night policy, tool condition and the return timer can produce a partial load.
- Wood reports distinguish collected, carried and stored logs. Crews unload into permitted Log Yard, Construction or General storage, including their verified stopped car within camp work reach. Full or inaccessible storage preserves cargo and retries every three minutes; manual Retry remains available. Delivery does not depend on the restock/resume-duty option.
- Wood trips retain exact log identities, borrowed tools and unfinished delivery across saves. Expedition schema 7 and wood integration version 2 retain older search and fishing saves and limits. Ordinary field clearing keeps its existing behavior.
- Companion overhead names are hidden while Viewpoint's 3D mode is active and return in isometric mode. This reads the optional native mode flag without changing the player's name-label setting.
- Car boarding now seeds a verified route through doors when approaching one of several possible door-contact tiles. Stopped roadside cars facing across their return route use bounded turn recovery when their front is obstructed and there is room behind. Original car failure details remain available after fallback or reload.
- Base policy switches use native checkboxes with wrapped labels. Rejected changes restore the previous selection, and remote camp policies stay disabled.
- Companion names remain visible during speech; their dialogue bubbles already sit above the name labels.
- Closing Base Watch or an expedition restores the primary camera, zoom and HUD, then waits for a completed solo frame before refreshing the primary player's sight and wall-cutaway caches once. A new view or world exit cancels the pending refresh, and an incompatible frame times out without repeating a partial reset. An outdated native installation is reported before opening a companion view.
- Ordinary blocked camp jobs, including sorting, get one automatic attempt every three minutes after repeated failures. Their targets and carried stock are retained, the Base view shows a retry countdown, and manual Retry remains available. A relevant access change can allow an earlier attempt; reloading preserves the saved wait. Unresolved native effects retain their existing recovery delays.
- Shelf sorters keep carried stock reserved for delivery, preventing ordinary bag packing from interrupting storage transfers. A packing action selected before the sorter claimed the item rechecks ownership before moving it.
- Fishing expedition leaders collect a real rod and bait from shared camp storage before walking or boarding a car. Missing supplies pause the launch and retry automatically; preparation survives reload, and the trip timer starts when gear is ready. Expedition messages use companion names instead of internal IDs.
- Store expeditions search the selected building in bounded steps instead of remaining near the entrance. Everything useful requests can collect camp stock beyond a carrier's personal supply targets, while respecting carry limits. A searcher who finds no eligible supplies pauses briefly without holding back productive teammates.
- Expedition crews switch off and verify their car's engine before getting out at a destination or returning home, including fallback parking and canceled departures.
- Upstairs container approaches remember a blocked native route and survey an alternate stair approach instead of repeatedly walking into the same locked door. Inside-door checks use public door geometry when the opposite-square helper is unavailable, and garage doors respect the game's physical-side rules. Distant or upstairs shelves get a bounded 45-second approach allowance while the no-progress timeout stays in effect.
- Expedition boarding uses the portal-aware route planner, so a returning driver can avoid a remembered locked doorway instead of repeatedly taking the native nearest-door shortcut. Boarding failures and deadlines retain the actual navigation reason and position.
- Markus's taxi finds stops across overlapping road zones and short junction sections, with a separate connected road arrival point beyond the camera. Pickup searches run in bounded slices to reduce call-time lag spikes while retaining physical clearance and road-route checks.
- The native bridge protocol remains `42.21-isocompanion-24`, targeting Project Zomboid 42.21.0.

## 0.26.63 - Natural sleep, camp work recovery and clearer tool requests

- Awake companions now gain fatigue using the player's native sleep traits, endurance and sandbox settings, allowing normal bed seeking and sleep without artificial fatigue timers.
- Storage workers reuse validated routes found during destination selection. Companions yielding in a narrow passage retain their clearance until the worker passes, and repeated requests to move are limited to one reminder every 30 seconds.
- Faction and camp maintenance scans resume across frames, keep complete inventory reports visible while counting, and respect the remaining background budget.
- Parked jobs get one bounded retry after a relevant access change. Older parked navigation failures receive one saved recovery attempt, while reloads and unrelated camp changes no longer repeatedly restart failed work.
- Floor sorting protects its exact carried item from ordinary bag packing, avoiding a loop of packing and unpacking that interrupted delivery.
- Production finishes deposits and physically returns borrowed tools before ordinary sorting. Tool searches also check Weapons storage for axes, and exact saved loan receipts preserve returns across cancellation and reload.
- Tool requests and missing-tool messages use plain language such as "I need a hammer." Useful distinctions, including a broken personal tool or an empty blowtorch, remain in the dialogue.
- Ending a crowd-yield request retires only its own physical movement, preserving newer routes and protected actions.
- The native bridge protocol remains `42.21-isocompanion-24`, targeting Project Zomboid 42.21.0.

## 0.26.62 - Floor-sort, bed, guard and planning fixes

- A floor sorter carrying a lot (loose rounds count one item each) no longer gets stuck when the item it picked up goes missing because you took it or it was used up. Before, the job kept its claim, the Sorting floor could not be removed, and the resident refused every order that takes it off base duty. A miss found over several updates is now checked once more in a single pass of up to 1024 items before the claim is let go.
- Cancelling a floor-sort job, for example by giving the sorter Follow, reads its whole pack in one go. One that carries a lot used to refuse the first order or two. If the item cannot be found at all, because the pack is very large or a bag in it cannot be read, the job lets the claim go instead of refusing. An item still in the pack stays there.
- A cancelled floor-sort item's old marker cannot reserve it again when the job picks up something else. Reservations match the exact current cargo, and abandoned items dropped back onto the Sorting floor can be collected again.
- A resident whose rest is cancelled while it walks to the bedroom light switch stops walking there. 0.26.61 only retired the walk to the bed itself.
- A guard pulled away from its post during the pause between patrol points walks back instead of standing where it ended up. A failed route still waits five seconds before trying again, wherever the guard is.
- The 5 ms route-planning slice for quiet camp work is given only while recent frames keep to the frame budget. When the performance governor raises its load level, every search gets the normal 3 ms slice.
- The native bridge protocol remains `42.21-isocompanion-24`, targeting Project Zomboid 42.21.0.

## 0.26.61 - Camp work, cargo and navigation fixes

- Cautious Follow and car-follow commands release base duty and owned work through the same transaction as Follow. A blocked release preserves the old order and options, and clearing an old convoy assignment records the new command once.
- Accepting a chair or bed use position retires that activity's exact approach route before seating. Cancelling an older break preserves a newer route. Support reports now include the accepted order, command serial, base duty, current decision and native seating context.
- Base guards keep one patrol destination until they arrive, then take their patrol pause. A nearby post no longer stops a pending search, and a farther post no longer changes destination every work update.
- Route searches return unused node allowance to the current frame so urgent planning cannot reserve all the ordinary workers' allowance without using it. Finishing pending edges or scoring a route counts as progress, preventing a progressing search from being restarted as idle.
- A small crowd nudge no longer throws away an unfinished route search. The original start stays fixed through nearby shifts, and the completed route must pass a fresh local join check before movement. Larger displacement, a floor change or a new owner still starts a new search.
- Planning reuses trap and furniture facts within one callback, reducing repeated native reads. The next callback checks the world again, so new obstacles still take effect.
- Field workers, expedition deliveries and vehicle unloading find the real cargo compartment on modded vehicles instead of assuming it is named TruckBed. Hidden zero-capacity placeholders, including the one on the '93 Ford F-Series, are ignored alongside seats and gloveboxes.
- A refused item or unavailable capacity check no longer becomes a false "trunk full" report that abandons crop delivery. The work pauses with the cargo retained and can be resumed; verified lack of space still leaves unharvested crops growing.
- Packing, shelving and automatic log-storage planning use the worker's native Organized or Disorganized capacity. Transfers recheck native admission before committing, including when a bag fills during the action.
- Body haulers keep their backward dragging movement while lining up with doors, yielding to another resident and recovering from a blocked step. Cardinal routes use matching distance guidance and rejoin a safe straight step after a drift. Recovery avoids climbs that cannot carry a body, and waiting to observe no longer switches the hauler into a weapon-ready pose.
- Quiet base-duty route searches may use a 5 ms slice. Fresh observations must confirm no danger, and an alarm, combat, stale observation or departure from camp restores the normal 3 ms limit on the next slice.
- A door stays open until the trailing body has cleared it, including a body hauled by another resident. An abandoned haul checks both the worker and body are on clear outdoor ground before releasing it; a misplaced body gets a fresh route before the next grab.
- Reading a chapter now lasts a randomly chosen one to three minutes, with the same page and skill progress per chapter. Its animation and action deadlines allow the longer session; danger and new orders still interrupt it.
- Emergency eating and drinking no longer cancel themselves repeatedly. A quiet camp contact also lets a higher-priority meal finish; evacuation and immediate danger still interrupt.
- A base worker settles an earlier scavenging action before starting a job. Sorting-floor pickup poses now release their own animation on failure or cancellation, preserve a newer action, and retry an item after a failed approach.
- Cleaning help now lists towels, sponges and brushes as well as brooms and mops. All eight vanilla stain tools work with bleach or Cleaning Liquid; workers can borrow and return either supply from marked storage even while a sorting destination is full.
- The native bridge protocol remains `42.21-isocompanion-24`, targeting Project Zomboid 42.21.0.

## 0.26.60 - The camp alarm

- A resident who sees zombies at the camp raises the alarm, and only those who can hear it know. One or two walkers within eight tiles of the camp get a quiet word. The resident who saw them keeps watch, the resident on watch and the nearest awake one who heard come to back it up, and sleepers sleep on. A lone watcher with nobody awake to hear walks over, wakes the nearest sleeper by hand, and goes back to its post.
- Three or more zombies, one inside the camp, or one breaking in get a shout. It wakes sleepers within earshot, and residents who hear it pass it on once. Whoever the defence policy names runs to the resident who saw them, and under any policy at least the nearest resident able to fight comes. One already nearer the zombies than the caller holds where it is. The rest stop what they are doing and stand to. A crowd of eight or more sends everyone to the Rally area.
- Walls and floors muffle a call, and a sleeper needs it closer. Deaf residents never hear it; Keen Hearing and Hard of Hearing change how far it carries. A shout carries to the dead as well. A woken resident is groggy for a few seconds and may go back to bed once it is over. One woken in the last ten minutes sleeps through the next stand-to, but not a fall-back.
- Every part of a response has a time limit. After half a minute (quiet word) or a minute (shout) with nothing seen, the resident who raised the alarm calls all clear. The Base tab shows the alarm while it is up: how many, on which side, who saw them and how many are answering.
- Sleepers no longer wake to zombies they could only have seen. Being attacked, a zombie right beside the bed, or one thumping on a door nearby still wakes them.
- Residents now sleep in beds whose bedroom light switch they cannot reach. Before, a resident waited at such a switch until its rest gave up, then tried the same bed again, and never slept. Now it leaves the light on after 12 seconds.
- Ordinary seated breaks now yield to assigned base work and check for queued jobs once a second. Sleep and explicit player orders keep their priority. Reading, diary, radio and TV seating no longer remove an eligible bed from sleep selection, and bed searches stay bounded in long narrow zones.
- Companions having a breakdown or mourning now reach clear floor before sitting and stand to find another spot if furniture or another body obstructs it. Quiet alarm wake-ups require physical bedside access and a capable helper.
- Floor sorting settles delivered logs before bundling, clears old selections and movement when cancelled, and finds exact cargo in crowded inventories and nested bags through a bounded search. Tree workers sharing one borrowed axe can finish after the trunk fills, keeping the axe accounted for until it can be returned.
- Changing interaction tiles no longer restarts a retained native route, including a stair crossing.
- A live probe (`-BaseAlertProbe`) runs the alarm in a cloned save. The sleep probe now keeps the save's own companions out of the bedroom doorway.
- The native bridge protocol remains `42.21-isocompanion-24`; update the bridge JAR and Lua payload together.

## 0.26.59 - Sorting floor and trash pile

- Two new camp zones, **Sorting floor** and **Trash pile**. Residents on base duty, Quartermasters first, pick up the exact items dropped on a sorting floor and carry each to marked storage of its category by the shelf sorter's rules; valuables wait for marked Valuables storage instead of going to General. Trash goes to the nearest free tile of a marked trash pile and stays there on the ground. An item with no marked storage, or only full storage, stays on the floor and the camp list names the missing category. When nothing of that kind, or no trash pile, is marked at all, the worker also says so once if you are nearby. Each zone is at most 256 tiles, and the two may not overlap.
- A sorting-floor worker who cannot store an item carries it back to its tile before putting it down, and an interrupted worker puts it down where it stands; neither drops it on the floor from across the camp. A worker who dies or is dismissed while carrying an item, or an item the player takes out of a worker's inventory, no longer stops the floor or keeps its zone and the camp from being removed. An item the worker has no room for is set aside like one with no storage: lighter items on the floor are still stored, and the job waits with the reason instead of finishing and starting over for the same item.
- Chop Wood with a car loads the logs into the trunk again. 0.26.58 checked each log, weight 9, against 80% of the worker's Strength limit, so an average companion with an axe in hand never picked one up and left every log on the ground. A worker holding none of the order's logs now takes one per trip, as in 0.26.57.
- Field work's closing report checks what is left of the area a slice at a time instead of reading the whole harvest area, about 800 tiles, in one frame.
- Asking a companion what it is doing no longer gets "busy with a job" while it heads to a tree, a burial ground, the pyre, an item to gather or store, the sorting floor or the trash pile.
- A new companion whose outfit resolves to no clothing is dressed in the stock everyday outfit. The 0.26.58 fallback used a call that only previews clothes on the player, so such a spawn always failed instead.
- The native bridge protocol remains `42.21-isocompanion-24`; update the bridge JAR and Lua payload together.

## 0.26.58 - Field work and companion sleep

- Chop Wood clears every eligible tree within eight tiles of the clicked spot instead of stopping after five. The leader may stay up to 25 tiles away. When the worker or trunk fills, companions continue cutting and leave new logs where they fall; they announce the start, capacity limit and whether trees remain.
- Away harvesting works through every reachable ripe crop in its existing 16-tile area, with its 32-tile leader range. A full bag or trunk keeps exact collected produce with its carrier and leaves unharvested plants growing. After a car unload, a skipped heavy plant is retried instead of lost from the scan. Companions announce a complete or partial result without dropping crops one by one.
- Tired companions seek reachable beds in marked Rest rooms, then elsewhere in the camp. Bed sleep averages six game hours on an ordinary bed, with bed quality and sleep traits adjusting it. Panic, nearby zombies and significant pain prevent ordinary sleep; an exhausted base worker can release a long-running job to rest. Native Get On Bed action handles the bed pose.
- A manually requested car wash now acts on visible blood below the automatic upkeep threshold. Loretta can board her encounter's locked car through a temporarily unlocked rear door, which is locked again after entry. New companions whose named outfit resolves to no clothing retry with the stock everyday outfit, or fail the spawn rather than appearing unclothed and unusable.
- Focused field-work tests cover multiple trees and crops, full bags and trunks, saved cargo, mixed crop yields, and the edge of each work area. The live tree probe confirms a worker continues to a second tree after its bag fills.
- The native bridge protocol remains `42.21-isocompanion-24`; update the bridge JAR and Lua payload together.

## 0.26.57 - Bodies come down from upstairs windows

- A Gravekeeper upstairs puts a body out of a window that opens over a clear drop to the grave or pyre floor, then goes down the stairs and takes hold of it again where it fell. A drag cannot take the stairs, so upstairs the hauler looks for such a window straight away instead of stalling for twenty seconds first. In 0.26.56 any open upper window would do, and a body could land on a porch roof, where the hauler put it down again every ten minutes.
- A window over a porch roof or a balcony, or over a roof one or more floors down, is never used, nor one whose body would land indoors, on blocked ground or outside the order's work area. Windows over open air are found too, where the game keeps no tile outside the wall.
- Upstairs with no such window, the body is set down where the hauler stands, at once, for a later try. It is no longer towed round for half a minute looking for outdoor ground, which upstairs is only ever a roof or a balcony.
- A body that falls is given ten seconds to land before it counts as lost, timed from the moment the throw lets go of it. Live, the throw let go three to seven and a half seconds after the action ended.
- Windows over open air are read off the indoor tile's objects, since Build 42's edge getters take edge types rather than a north flag. A window frame counts as open only with no glass window in it, because a frame reports itself climbable even with its glass shut.
- A companion walking down stairs no longer freezes on the treads when its job changes the set of tiles it may stand on. It keeps its route while the tile it is heading for is still on offer, and otherwise waits until the stair crossing reaches a floor. A Gravekeeper going down to a body it had put out of an upper window stalled there in four of five live runs.
- A body is laid on a pyre, not beside it. A hauler walks backwards with the body trailing it. It now drags onto the pyre tile and, if the body is not over the pyre yet, on to the tile past it in the way it is walking. The body goes down as soon as it is well inside the pyre tile, judged by where the grappled body really is. On a one-tile pyre the body used to land just short, and the order blocked after two tries.
- A throw the game does not carry out leaves the body standing by the window as the zombie it is while dragged, and nothing turned it back into a body. It is now settled into a body where it stands, taken hold of again and thrown once more; a second miss sets it down for a later try.
- A Gravekeeper steps up to a body before taking hold of it. Arriving on the tile beside the body is not reaching it: a body lies anywhere in its tile, and live the pick-up began up to two tiles away, with the hands reaching for the floor beside the body. It now steps in to within about 0.85 of a tile, for three seconds at most, and the approach no longer walks it back while it steps.
- A body dragged back onto a pyre is no longer let go beside it while the pick-up animation still locks movement; the drop waits, within the drag's stall limit.
- A camp area on an upper floor no longer keeps a body collection searching forever. Tiles the game keeps no upstairs tile for, over loaded ground, no longer count as unloaded.
- A new live probe (`-UpstairsHaulProbe`) drags a body from one upstairs room to a window in the next, throws it, follows the Gravekeeper down the stairs and burns the body on a ground-floor pyre. A camp with no upper floor adopts the nearest suitable two-story house in the disposable clone.
- The window search looks at a slice of tiles per update instead of about 340 wall edges in one frame.
- A blocked camp job still writes its reason to the game log, once while the reason stays the same, but no longer counts as a diagnostic report on the Support page. Rain, night and an empty burial area are routine.
- New tests cover a throw that keeps the body in hand, a thrown body that cannot be found, a throw that never finishes, a window that is out of reach, has no route or shuts on the way, a grab side that cannot be reached, and the five-minute drag limit. Upstairs they cover windows over open air and over a floorless tile, a body that takes time to fall or is let go late, and every kind of window refused above, including shut glass in an open frame. Others cover a changed set of work tiles during a stair crossing, a drop asked for while movement is locked, a one-tile pyre, a body laid down as soon as it is over the pyre, a body the throw left standing (settled and thrown once more, and only once), stepping up to a body before taking hold (and not being walked back), and a body search over a camp with an upper floor.
- The native bridge protocol remains `42.21-isocompanion-24`; update the bridge JAR and Lua payload together.

## 0.26.56 - Hauling bodies out of houses

- A Gravekeeper now takes hold of a body from the side its drag route leaves by. A hauler walks backwards facing the body, so a body grabbed from the other side first had to swing round the hauler, and in a furnished room it caught on furniture or a door frame and pinned the hauler in place.
- A drag through several doors is no longer cut off after ninety seconds. A drag now gives up only when the hauler reaches no new tile for about twenty seconds, or after five minutes in all.
- A drag that stalls or finds its route blocked indoors puts the body out of a nearby open or broken window with the stock throw, once per haul. The hauler then goes out, takes hold of the body again and carries on. Shut or barricaded windows are never used, and the body only lands on ground the order may work.
- The native bridge protocol remains `42.21-isocompanion-24`; update the bridge JAR and Lua payload together.

## 0.26.55 - Corpse hauling and driveway fixes

- A companion dragging a body for a Gravekeeper order now puts it down before doing anything else: when the order is paused or blocked, when it has no production job in hand, and before eating, scavenging, downtime or any other activity. Companions no longer walk to containers with a corpse in tow.
- A body that cannot be taken out of a room, for example one whose only ways out are windows, no longer keeps its hauler dragging it around indefinitely. After a bounded search for clear outdoor ground the body is put down where the hauler stands, the order waits for its usual retry, and that body is left alone for ten minutes instead of being grabbed straight back.
- Fixed a camp job crash ("Object tried to call nil") when a Gravekeeper order was blocked while the worker still held a borrowed shovel. The game's Lua does not always provide `next()`; the two remaining uses are replaced and a source check rejects new ones.
- A car expedition coming home now turns into its planned driveway on the road and parks in the marked bay. Before, a car that arrived facing along the street could not start the final parking leg, and the squad got out on the road and walked.
- Production orders now record why they were blocked in the game log.
- The native bridge protocol remains `42.21-isocompanion-24`; update the bridge JAR and Lua payload together.

## 0.26.54 - Carrying limits and recovery fixes

- Companions again pick up, drop, saw, cook and trade against their inventory's physical limit. The Strength-based carrying limit from 0.26.53 now only decides when a companion shelves surplus into marked camp storage and when a field trip ends. Companions no longer drop ordinary gear on the ground away from camp, log sawing no longer stops as overloaded, and chefs and trades work at everyday weights.
- Shelving at camp under the Strength limit only uses marked storage, never the ground, and never pulls a companion on Stay or Guard off its post. Expedition members do not start it, and a member still shelving when a car expedition departs stops and boards instead of holding the trip until it gives up. Keys are never shelved or dropped as surplus.
- A field worker carrying none of the order's cargo can still harvest one heavy plant, such as pumpkins or watermelons, or pick up one log, when it fits the inventory. The trip then ends at the Strength limit.
- Strong, Stout, Weak and Feeble change a companion's carrying limit all the time, instead of only for a moment after each health update.
- Washing a car with an empty water container no longer times out while choosing a sink. A storage shelf that cannot be reached cools down instead of being retried constantly, and the camp cleanup after a field trip still finishes.
- A companion driver whose car is held by something its bumper scan cannot see, such as a wall corner beside a front wheel after a tight turn, now reverses a short way with the wheel at opposite lock and drives on, instead of pushing forward until the trip gives up. It never reverses without room behind, and backs off at most three times before the route has to make real progress again.
- A field order no longer waits forever for a worker who died. Expedition searches no longer give up on a container while the companion walks around a wall to reach it, and a distant Follow is refused only when the companion is truly sealed in.
- The native bridge protocol remains `42.21-isocompanion-24`; update the bridge JAR and Lua payload together.

## 0.26.53 - Formation, carrying, and field cargo

- Close followers walk into formation and jog only when their assigned slot falls farther behind.
- Companion carrying uses the game's Strength and condition calculation with trait effects, instead of treating the inventory container's 50-unit limit as the actor's carrying capacity. Cooking and trade checks also respect the actor limit.
- The Traits panel displays the localized Nutritionist name rather than the internal `Nutritionist2` ID.
- Returning crop and tree workers prioritize storing their exact trip cargo and other excess supplies at camp while keeping protected gear and provisions. Logs use a marked log yard when available, and unavailable storage leaves cargo with its carrier for a later retry.
- Field harvests in carried bags are found and transferred by item identity into the selected car trunk. A completed car trip checks for remaining cargo before closing.
- Expedition travel and return recover more reliably from blocked road segments and parking approaches. Interior search chooses reachable targets without repeatedly cancelling a valid path.
- The native bridge protocol remains `42.21-isocompanion-24`; update the bridge JAR and Lua payload together.

## 0.26.52 - Water, corpse carrying, and driveway fixes

- Companions refill their drinking containers from usable nearby water sources. Corrected source selection and water refill state handling so a failed source does not leave the worker stuck or falsely report a refill.
- A companion carrying a corpse now keeps the body trailing behind during movement instead of pushing it ahead. Doorway dragging remains supported.
- Car expeditions accept a verified straight driveway connector up to 100 tiles from the road. Departure and return follow the actual connector from the parking bay, including fuel planning, rather than failing with `road_access_too_far` at the previous short limit.
- The native bridge protocol remains `42.21-isocompanion-24`; update the bridge JAR and Lua payload together.

## 0.26.51 - Field harvest and recovery fixes

- Crop workers estimate the next plant's yield and stop or unload before it would exceed their carrying capacity. An overload order still observes its configured limit.
- A worker can shelve their own completed harvest in marked camp storage when no car was chosen. Another worker's harvest and active field cargo remain protected.
- Harvests, borrowed tools, expedition receipts, quest items, chef and cleaning supplies, trade recovery items, and other reserved work cargo no longer make companions discard their own food or gear as surplus. Genuine excess personal gear can still be sorted.
- A woodcutter can keep working with an axe still owed to an earlier car; the exact return obligation remains recorded for later recovery.
- Fixed Lua calls that could lose a second return value in cooking, cleaning, medical care, companion recovery, oddball bed entry, field work, and taxi arrival. Corrected faction counts in diagnostics and removed an encounter-only gate from ordinary ambient survivor spawning.
- A failed native action handoff now releases its pending state and reports the queue failure instead of leaving the companion waiting indefinitely.
- The native bridge protocol remains `42.21-isocompanion-24`; update the bridge JAR and Lua payload together.

## 0.26.50 - Companion emote and care animation fixes

- Companion clapping and surrender gestures now end after a short pose. The game treats both as looping emotes, so companions already stuck in either pose are released after loading as well.
- Player bandaging of a companion uses the game's other-person treatment reach instead of the self-bandage animation, which could show the hands-up fallback.
- Fixed a camp-zone removal crash when a work receipt still targets that zone, and ensured removing a terminal farm receipt deletes the selected receipt rather than another one.
- Fixed household dispute resolution when its relationship is gone, and Loretta's clipboard interaction after her rear car door is opened.
- The native bridge protocol remains `42.21-isocompanion-24`; update the bridge JAR and Lua payload together.

## 0.26.49 - Expedition delivery and return review fixes

- Expedition delivery records now close once nothing they wait for can still happen: an item eaten, dropped, or handed over before storage, a restocking member who died or received a newer order, or a camp that was moved or abandoned. An item counts as gone only when every squad member and the expedition car's trunk could be inspected; dormant, restoring, or respawning companions and an unloaded car keep the delivery open. A full list of 32 deliveries now drops its oldest unfinished record instead of refusing new expeditions; its items stay with their carriers as ordinary gear.
- A squad that cannot find its way home, typically from an upper floor, stops after four fresh route attempts, holds, and radios its position: "Can't find a way home from near X, Y." Answering return or push on, or reaching the squad on its floor, starts one fresh attempt. Reaching a waypoint resets the count, and reloading still rebuilds the route.
- The Expeditions panel describes every car-trip phase, such as driving to the destination, parking at base, or getting out of the car, instead of showing a raw text key. A phase without its own phrase falls back to the plain "Leader nearby" line.
- A field harvest kept for pickup because no car was selected now goes into matching camp storage once its carrier is inside the camp. It is still never dropped, and only that worker's own harvest qualifies.
- Saved borrowed-axe returns from field work are validated before restore. A malformed entry quarantines the field-work save unchanged instead of loading bad data.
- Chef supply receipt tags are removed from returned and leftover items when a cook finishes or is cancelled. Farm diagnostics use the shared rate-limited log channel instead of printing on every attempt.
- The native bridge protocol remains `42.21-isocompanion-24`; update the bridge JAR and Lua payload together.

## 0.26.48 - Expedition delivery and base integration

- Ambient and debug survivors now spawn on ground-level tiles even when the player is upstairs. Final spawn validation rejects detached roof floors that appear safe to the game's native checks but offer no way down.
- Expedition return keeps an exact ledger of requested items found on companions, in their bags, or in the expedition car trunk. Workers carry those items to the appropriate marked camp storage without moving unrelated gear or counting a deposit before it succeeds.
- Storage delivery tries every matching area, including fresh and shelf-stable food destinations. When matching storage is full or inaccessible, the cargo stays where it is and delivery retries when conditions change.
- The optional Restock and resume base duty launch setting refills safe food, drinking water, clean medical supplies, and compatible ammunition from marked storage, then returns squad members to their prior base roles. Missing stock is reported, and newer player orders take priority.
- Radio progress reports, the Expedition panel, and the debrief show requested, collected, brought back, stored, and pending counts with named finder and carrier credit. Pending deliveries and reports survive save/load and later expeditions.
- The native bridge protocol remains `42.21-isocompanion-24`; update the bridge JAR and Lua payload together.

## 0.26.47 - Expedition return and field-work polish

- A nearby expedition leader now shows the observed mission phase in the panel. When only a squadmate is visible, the panel says so instead of treating the whole team as unseen.
- Return trips retry stale navigation and stair routes instead of holding indefinitely. A follower stranded on the last stair tread aims for a verified lower-floor exit, and an idle straggler receives a bounded regroup request.
- When a selected field-work car has a locked trunk, one follower boards, unlocks it from inside, exits, and then the squad begins harvesting or chopping. A failed entry or unlock pauses the order with a reason; a successful unlock gets a short companion remark.
- Away crop and tree orders mark only the clicked tile with one temporary green circle. Camp storage-full speech uses the companion's own chat element so its bubble appears over the worker.
- The native bridge protocol remains `42.21-isocompanion-24`; update the bridge JAR and Lua payload together.

## 0.26.46 - Camp storage and field harvest

- Camp jobs try every matching marked storage before pausing for lack of space. The Base panel identifies full destinations, and a worker gives one spoken warning until space opens. Car unloading follows the same rule rather than scattering items.
- Added Valuables storage for loose jewelry, watches, wallets, cash, gems, and precious metals. Equipped and personal items remain with their owner. Existing general or clothing storage still works when no Valuables area is marked.
- Added an outdoor log yard. Workers can leave loose logs there without rope, tie four logs with the vanilla bundle when rope is available, and open bundles again when construction or carpentry needs logs.
- Off-base crop harvesting now covers 16 tiles from the marked spot, tolerates the player 32 tiles away, and can use the recently driven car within 40 tiles. Crops are protected from generic surplus dropping: workers unload them to the selected trunk in bounded batches, or keep them for player pickup when no car is selected.
- The native bridge protocol remains `42.21-isocompanion-24`; update the bridge JAR and Lua payload together.

## 0.26.45 - Field work and recovery fixes

- Field workers keep polling their native work action while following the player, so chopping fallback and timeout recovery can run. Urgent danger still interrupts the work.
- Two field workers can share one car axe without pausing the whole order. Full workers without a car finish or resume after unloading. Car loading requires direct trunk access, and stale cargo and axe reservations release after an order ends.
- Chef supplies retain exact ownership through save/load even when native item IDs change. Missing supplies can be cancelled safely; returned supplies go to their original containers without taking a similar personal item. Oven recovery identifies the cook's own stove, and raw-food safety uses the native uncooked-food getter.
- Markus's taxi resumes boarding after reload and retries a held departure. A safely parked, empty, paid cab can retire once it is off-screen if no road exit becomes available.
- A restored generator refuel receipt follows the exact marked fuel can's new native ID, while genuinely conflicting receipts remain rejected.
- The native bridge protocol remains `42.21-isocompanion-24`; update the bridge JAR and Lua payload together.

## 0.26.44 - Loose ends from the 0.26.43 review

- Following squads can take one-off field orders from the ground right-click menu: harvest ripe crops or chop up to five trees near the marked spot. Companions claim separate targets, use native work actions, and regroup when the player leaves. They load exact gathered items into the last nearby non-taxi car the player rode, or carry wood without a car. A full or unavailable selected trunk pauses delivery instead of switching cars or dropping supplies. The Squad panel shows progress and offers Stop and Resume.
- A follow car that cannot keep up is handed back. A blocked road, a dead engine, a car left outside the loaded area or the player taking that car now ends the assignment with one note, and the companion rides with the player again instead of sitting in the parked car or being refused a seat.
- Camp car and generator chores no longer jam. A worker who dies mid-chore, a can or pump the player takes, or a storage that is unmarked no longer leaves a job that retries hourly forever or refuses to be cancelled, and abandoning the camp is never blocked by one. A borrowed item's reservation counts only while its job still names it, the tire pump and wash water are protected from hauling and sorting like gas cans, and a fuel, tire or wash reading that does not add up now ends the job with the item taken home, instead of retrying every hour or refusing to be cancelled. A companion who dies carrying a chore item leaves it on the body as an ordinary can, pump or bucket.
- Route checks treat only teammates and the player as moving traffic. A zombie standing on a square is a blocked square again, so a Follow column never plans its path through one.
- Car and generator menus offer camp chores only where the camp can reach, the follow-car submenu appears only when a recruited companion is nearby, and every unavailable option explains itself in a sentence instead of an internal code.
- The live convoy test helper is no longer part of the shipped bridge JAR; it is compiled into the disposable live-run agent. Release checks now require the current changelog entry to name the bridge protocol it ships.
- The native bridge protocol remains `42.21-isocompanion-24`; the bridge JAR changed, so update it and the Lua payload together.

## 0.26.43 - Camp upkeep and steadier following

- Moving Follow squads keep a stable close column on clear ground, use short jog bursts to regain their assigned slots, and return to the safe trail through doors and obstacles. Living teammates are handled as moving traffic during route checks.
- The companion scheduler and navigation search slice now have 3 ms budgets. A test-only loading-gate agent starts isolated live harness runs without a manual click.
- Medics following a running player only break formation for nearby reachable casualties; failed approaches receive a short retry cooldown.
- Base-duty companions can refuel parked cars and generators from marked camp storage. Parked cars can also have their tires inflated and bodywork washed using stored supplies. Vehicle and generator context menus offer one-time work orders.
- Companions following the player no longer stop to fight zombies safely separated by tall fences or closed doors. Open doors use their current state during combat and route checks, so an old blocked sight result does not hold up the squad.
- Moving formations track the predicted follow point inside a tile, reducing repeated pauses on open ground. The final short movement checks native collision before advancing.
- A companion can follow a player-driven car in another vehicle, and hunger and thirst advance at one-third of the player's rate. Cloned-save harnesses cover car work, squad routing, and door entry.
- The native bridge protocol is `42.21-isocompanion-24`; update its JAR and Lua payload together.

## 0.26.42 - Safer squad fighting

- Companions coordinate their attack lanes around small zombie groups, backpedal into weapon-specific swing range, and begin a swing as a zombie closes instead of waiting for a grab.
- A lone fighter can use guarded kiting attacks against up to three zombies. A fallen or rising zombie can be finished while other nearby zombies remain down, provided no standing threat can reach the fighter.
- If a pen or other last weapon breaks against one isolated zombie, a healthy companion can close to shove range and stomp it. When a usable backup is carried, the companion first makes room, then equips it and resumes fighting.
- Combat and live test harnesses now check native hit effects, survivor health, weapon timing, backup equipping, and actual arena outcomes in cloned saves. The native bridge protocol remains `42.21-isocompanion-23`.

## 0.26.41 - Markus's taxi and companion response

- Markus Sloane can be booked over a walkie-talkie. He drives to a safe pickup, takes a quoted fare, follows the destination you mark on the world map, then drives away and despawns after everyone and their belongings are out of the cab. His car and booking recover across save/load without creating a second taxi.
- The boarded passenger can use **Markus's Taxi** from the car's right-click menu to choose a destination or offer fare. Markus asks for a map destination after a short wait; the radio no longer asks where he is once you are aboard. He approaches at 20 km/h and takes taxi corners at twice the ordinary corner target speed.
- Markus stays out of the regular companion roster and cannot be recruited. Pickup unlocks the passenger door, and companions following a player already seated in a locked car can use its front passenger door. A Masterson Horizon regression covers its two side doors and three passenger seats.
- Follow formations keep their fan-out while the player moves on open ground. Companions face a zombie before starting a shove, can support one another around a target, and react to nearby downed zombies and threats with fewer idle holds.
- Driving and encounter test harnesses gained taxi booking, fare, persistence, seat, corner-speed, and long-route coverage. The native bridge protocol is `42.21-isocompanion-23`; update its JAR and Lua payload together.

## 0.26.40 - Camp storage, survivor spacing and route fixes

- Reduced the hygiene effect layer to a one-pixel mouse-transparent element so it cannot cover world right-click aiming or ground menus. The stream and shower effects keep their screen-space drawing behind windows.
- Standalone updates now accept verified Living Fellows launcher entries after another mod changes the launcher file, without rewriting those changes. Uninstall removes only Living Fellows' launcher class and bridge JAR when other settings changed, preserving third-party VM options and classpath entries.
- Added Clothes as a marked camp storage category. Sorting and car unloading place clothing there while keeping already filed clothing in place.
- Camp storage overlays stay steady during routine refreshes; removed marks still clear promptly.
- Companions strongly prefer a nearby open door over breaking through an intact closed window.
- Random survivors appear farther from the player. Recruitment slows future survivor attempts progressively as the group grows, while preserving the sandbox encounter frequency setting.

## 0.26.39 - Clearer companion conversations

- A companion already close enough to talk can move around nearby furniture, vehicles, or walls to find a clear speaking position instead of ending the conversation immediately.
- Another person standing with the conversation partner no longer blocks a clear line of speech. The Talk panel distinguishes a blocked approach from missing navigation.

## 0.26.38 - Car expedition recovery

- A car expedition can recover when its driver dies: it stops the car, gets living passengers out through verified exits, chooses a new leader, and continues on foot. A blocked exit waits and reports why.
- A recall while the squad is boarding or driving records the return reason, so saved missions still head home after reload. Older car saves missing that reason are migrated when restored.
- A temporarily blocked parking bay gets a short retry. If the obstruction persists, the squad leaves the car safely and continues on foot. A car missing after load receives a bounded wait for the full team before foot recovery.
- Bounded driving deferrals prevent boarding from looping forever. Car positions retain fractional coordinates through save validation, and the support report includes the car leg, state and blocker.
- Companion gifts are accepted only while the offered item still belongs to that companion and remains giftable. Vehicle collision checks avoid ramming zombies through solid walls.

## 0.26.37 - Car expeditions and camp gifts

- Added ground-floor Parking areas to camp marking and overlays. Expeditions now offer **Drive car** alongside walking routes, with a selected car, visible refusal reasons, and checks for real seats, key, fuel, mechanical condition and road access.
- The squad boards through physical doors, drives under the companion leader's second view, gets out for the site, and returns to the marked parking area. Vehicle failure enters verified foot recovery; blocked exits and unsafe parking hold the mission with a reason.
- Car missions save their exact vehicle, roster seats, parking snapshot and leg. Reloaded trips check the car and team before automatically re-boarding; explicit holds remain held. The combined native bridge protocol advances to `42.21-isocompanion-20`.
- Skilled companions can hotwire a parked car from the driver's seat, then get out and report whether it worked. Hotwired cars need no key for companion driving, including vehicles beyond the standard sedan; an uncalibrated vehicle gets a conservative fuel budget.
- Boarding now opens the real door first. A driver who cannot unlock it breaks the driver window, reaches the lock, opens the door and then enters. Locked passenger doors remain locked when their owner cannot open them.
- Cars still run down isolated zombies. A group of six or more ahead enters the existing car-width avoidance scan, so the driver steers around it or stops when there is no clear route.
- Recruited followers ready usable carried weapons before a fight. Unarmed followers split evenly between fighting and withdrawing. Gifts of weapons earn a thank-you, and close companions can rarely walk over and offer a small item with an accept or decline choice.
- The base role summary agrees with its job selector when a role is not assigned, and the job hint is available on hover.

## 0.26.36 - Your own companion settings

- Existing rough companion lines now have clean alternatives when Companion profanity is disabled.
- Deeper companion voice pools vary combat refusals, work reports, missing-tool requests, fishing, travel chatter, gestures, rituals, nicknames and plans while keeping their existing timing.
- Corey's diary comments stay at every third witnessed kill after his notebook fills, and their six openings continue rotating through saves.
- **Options → Mods → Living Fellows** has four settings that apply as soon as you press Apply and are kept on this computer for every save: **Companion chatter** (Normal, Less, Rare), **Coughs and sneezes** (Normal, Rare, Off), **Ordinary colds** (on or off) and **Protect recruited companions from player attacks** (off by default).
- Less and Rare chatter double or quadruple the gaps between incidental remarks: idle jokes, place comments, table talk, stray thoughts and walking banter. Replies, orders, combat calls, medical warnings and rescue calls keep their timing.
- Coughs and sneezes come at most once a real minute on Normal and once every five on Rare, or never; this holds for both the game's own symptoms and the scripted ones. Turning ordinary colds off clears a companion's cold and stops new ones; Knox infection and wound infection are untouched.
- With protection on, your melee swings, shoves, stomps and shots, and the blast of your own explosives, don't hurt a recruited ally, and your swings no longer bloody it or knock its helmet off. Hostile, exiled and unrecruited survivors stay hittable. Fire, burns and hitting a recruit with a car still hurt.
- The native bridge protocol is now `42.21-isocompanion-15`, because the bridge gained the protection and comfort calls. Update the Lua payload and the bridge together; with an older bridge, protection and cough timing would quietly do nothing, so it is reported as stale.
- A companion whose seat entry fails no longer freezes beside the chair. The failed entry leaves it at the stock entry point, flush against the seat, and the companion's own collision check started every step inside the chair, so no step was ever clear: in a playtest a companion stood still for minutes, unable to scavenge, sit or reach a radio. A step out of an obstacle onto ground the companion can stand on is now allowed; the walk itself still uses the game's collision.
- A blocked camp job's log line now names the companion that was working it.
- Companions no longer end up standing inside each other. Build 42 never pushes player-type characters apart, so two companions sent to the same container or work spot arrived on one tile and stayed there, and a companion you walked onto stayed under you. A free companion that has stood overlapping a still companion, or you, for a moment now steps to the nearest clear tile; when both are free only one moves, and a busy one is never pulled off its work. It happens at most once every ten seconds per companion and waits while zombies are close. When several tiles serve the same job, companions now pick one that nobody is standing on or heading for, and fall back to a shared tile only if every tile is taken.
- Bridge control tests cover the protection gate, including the blood and helmet veto during your own swing, and the comfort timers; gameplay and UI harnesses cover chatter scaling and the options page. Each was confirmed to fail without its fix.

## 0.26.35 - Strange Folk rescues and hands-on companion care

- Strange Folk arrive: 65 rare, one-off characters, each with a place, rules, voice and ending of their own, from a butcher with a back room and a deputy still running her checkpoint to a grandmother guarding a child's bedroom and a man smeared in the dead so they leave him alone. From the third day, one may settle into a fitting building 35 to 90 tiles from you that you can't see at the time, every three days by default, with at most two stories running at once. Each appears once per save, sleeps while you are far away, and never meets an expedition. They use the standing, trade, combat, navigation and recruitment rules of households, and many can join you. Right-click near one for **Living Fellows → Strange Folk**.
- Two sandbox options control them: **Strange Folk encounters** (on by default; strangers already met stay) and **Days between Strange Folk encounters** (1 to 14, default 3).
- Among them: Gale Mercer at the GigaMart, Butch Kittredge at the butcher shop, Cecil Ray Haskins at the gun counter, Hollis and Duchess, the Party in Room 12, and Ranger June with ten named rabbits.
- Shops react to real item transfers and paid trades. The party uses real barricade jobs and door-slot barter. Named animals retain native IDs through saves and are never silently cloned after unloading.
- June's rabbit quiz uses the animal nearest the player. Juniper's escape uses native animal pathing and is only reported after she actually travels away; finding her earns trust.
- Three of them are new rescues and camp stories: Walt Reed at a forest camp with a real fire, fishing kit and a story told in several beats; Eli Rourke to a locked garage with a broken leg; and Nate Duvall to a closed room where he is running out of water. Their progress survives save and reload.
- Eli and Nate call for help on 90 MHz while their areas are loaded, Eli every 90 seconds and Nate every 110. A call counts only once a powered portable radio you hold or wear, tuned to 90 MHz with its volume up, actually receives it intact: from more than three tiles away and within 90% of the survivor's range, where the game does not scramble the text. Storm static can garble one call; the next one gets through. Replying needs a working two-way radio, and marks the rescue location on the map. Eli needs the player's real splint and clean bandage through the medical panel before he can join. Nate receives actual clean water from the player's inventory, drinks from the container, and needs about two minutes to recover before he can join.
- Medical Check now uses the game's timed examination and patient body-part panel for nearby companions, including Eli. The player can treat real injuries with their own supplies; the patient waits while the panel is open, and the session ends if the player leaves or danger arrives.
- Giving a companion a weapon, clothing or a bag through the borrowed loot pane prompts a safe loadout review, including favorite items. The pane offers **Equip on** and **Wear on** for the exact selected item, even when it sits inside a bag, without equipping the player. Explicit equipment choices remain in place while usable, and transferred or restored equipment is checked against the game's actual worn and hand slots.
- Companions have nicknames. About one survivor in eight arrives with one, usually from the old job; friends coin them in passing, and deeds earn names such as Pans, Slugger, Reaper, Ghost, Nine Lives or Hooks. Companions can name you too. Right-click a recruited companion for **Give nickname...** and **Clear nickname**, and untick **Show nicknames** under **More** for plain names. Friends use a liked nickname some of the time, close friends shorten first names, and rivals use a name someone dislikes. Two sandbox options: **Companion nicknames** (on) and **Rare famous namesakes** (off), which lets a very few survivors share an exact name with a fictional zombie-story character.
- New survivors draw from about 250 first names and 150 surnames, many borrowed from zombie films, shows and games, and never share a name with anyone currently around you except their own family. Survivors met in a police station, hospital, Spiffo's, farm or similar place are usually dressed for it.
- A fallen companion's cross shows their full name, nickname included, and a keepsake put in Memorial storage carries it too.
- Companions no longer swing, shove or stomp through a wall, closed door, barricade, closed window or tall fence; they move to an opening instead. Under Weapons Free a melee swing may still go through a closed, unbarricaded window, and a weapon the game lets strike through a see-through fence can still reach.
- Added focused Kahlua behavior checks for the encounters and readable status labels for Strange Folk actions.
- New camps start with a 25 by 25 camp area instead of 15 by 15. A camp that still has the older 13 by 13 or 15 by 15 default area grows to 25 by 25 when the save loads; a camp area you drew yourself keeps its size.
- Zombies now really ignore the Gut-Cloaked Man while his cloak lasts and Window Spiffo while he poses. Build 42 quietly refuses the game setting they used for any character without a cheat role, so zombies could still attack them. The native bridge now owns that flag, and the mod only trusts it after reading it back from the game.
- The native bridge protocol is now `42.21-isocompanion-14`, because the bridge gained that flag. Update the Lua payload and the bridge together; an older bridge is reported as stale.
- The encounter room guard listens to zombie updates only while it protects a room. It used to be called for every zombie on every update for the whole session.
- Generated companions no longer get the surnames Wilson, Sutton or Vickers, which belong to Strange Folk characters. A source check now fails if a Strange Folk surname can be generated.
- Elmer's clean story line belongs to the line it replaces instead of its position in the story, so reordering his lines cannot swap the wrong one.
- Twenty-five existing Strange Folk encounter suites, the strike barrier regression and the grave marker harness were written but never run by the project gate. They now run in it, alongside an Elmer story check and focused checks for the new rescues, camp story, medical panel and companion equipment. A source check fails when an encounter harness is not reached from the gate.

## 0.26.34 - Companions left in a parked car

- A companion left sitting in a parked car no longer disappears when you travel far away. The game unloads the car with its area and later loads it again as a new car, which left the companion seated in the old one, out of sight for the rest of the session. The companion now leaves that seat when the car unloads, and comes back standing at the car's door as soon as the area loads again. If the car is not there, it comes back where the car stood.
- A companion saved while seated in a car comes back on foot beside it after a restart. It was restored as a stored passenger tied to the car's runtime number, which the game hands out again on every load, so it usually never reappeared.
- Cars are now recognised by their vehicle database id, which survives unloading and restarts.
- Core tests cover releasing the seat without writing the old car back to the vehicle database, placement at the door of the reloaded car, the ten-second fallback when the car does not return, and the on-foot restore. Each was confirmed to fail without its fix. A cloned-save live run confirmed the original fault: with its area unloaded, the companion was still seated in the removed car.

## 0.26.33 - Companions come back after a long trip

- Companions on base duty, working, staying or guarding are put back in the world as soon as their area loads again after you travel far away. They used to wait until you came within 30 tiles of where they last stood, although the game loads about 76 tiles around you. A companion at a far field, woodpile or guard post stayed missing, still listed on the roster, until you walked over to it or restarted the game. A restart already restored them this way.
- Following companions still catch up with you as before.
- A core test reattaches a posted companion 49 tiles away once its square loads, and the cloned-save live check now returns 45 tiles from home before going in. Both were confirmed to fail with the old 30-tile rule. In the live run the companion was missing at 49 tiles with its square loaded.

## 0.26.32 - Companion inventory and Medical Check

- A recruited companion standing next to you, within one tile on the same floor, appears as a named backpack in the loot pane. Its inventory opens there without a Stay order or a pause in what it is doing, and the backpack goes away when it moves off.
- Taking a wielded, attached or worn item out of a companion's inventory also takes it out of the companion's hands or off its body. The game's transfer only unequipped the player, so a hammer taken from a companion's hand stayed equipped there and could come back as a second hammer after a save and reload.
- A lit candle or hurricane lantern taken from a companion is released from its hand too. The game hands those over as a new unlit item, which left the companion holding a lit one that no longer existed.
- Right-click Medical Check on a companion opens its health and wound summary. It used to do nothing.
- Another mod that wraps the game's item transfer after Living Fellows no longer stops the runtime from shutting down on the way to the main menu. The Living Fellows wrapper stays in that chain and does nothing until a companion inventory opens again.
- The companion transfer harness now runs in the gameplay suite and covers the hammer, the lit lantern and a wrapped transfer chain. A runtime check covers teardown with a wrapped chain. Each new check was confirmed to fail without its fix. The full gate passed 9 of 9 stages.

## 0.26.31 - Sorting, memorial and Base Watch fixes

- Sorting no longer empties correctly filed shelves. Build 42 reports every hand weapon as a weapon, so 0.26.30 moved hammers, axes and shovels from Tools to Weapons storage, where camp jobs never look for tools, and sorted shotgun shells, magazines and pills out of Ammunition and Medical. Items are now classified by the game's own display category first, a specific shelf keeps anything that is not surely misfiled, and hand tools may live in Tools or Weapons storage. General and work-output storage are still emptied into the right categories, and planks now go to Construction instead of Weapons.
- Memorial storage is never a source. Sorting, the Chef, supply fetches and every other withdrawal leave it alone, as scavenging already did.
- The Base Watch watcher no longer steps outdoors for a toilet break, which handed the camp view to another resident. Without a reachable toilet it skips the break until the next one.
- The shower and stream effects draw behind windows and panels instead of on top of them.
- Gameplay harnesses cover each fix with real Build 42 display categories, and each new check was confirmed to fail without its fix. The full gate passed 9 of 9 stages.

## 0.26.30 - Camp work and companion downtime

- Automatic production checks eligible roles during each audit, so a busy worker no longer delays corpse disposal and other jobs. Woodcutters continue until marked log storage is full.
- Sorting can move misfiled items from any marked, withdrawable crate into the right category. Chefs can find recipe ingredients and tools across marked storage categories, use Food storage after fridge power fails, and try another destination when one is full.
- Corpse pyres recognize usable firestarters with the game's StartFire tag, including ones carried in bags. Burial and burning still require their respective safe marked zones and supplies.
- Native vehicle boarding settles companions into the inside passenger position. Base Watch and expedition view cleanup restores the clock and speed controls; base overlays respect the player viewport in split screen.
- Companions gain shower and toilet downtime actions with animation, effects, sound, and contextual dialogue. Rare contextual thoughts and replies expand conversation variety.
- Gameplay and production harnesses cover the new camp, hygiene, vehicle, and view behavior. In-game visual checks remain useful for the new animations and split-screen presentation.

## 0.26.29 - Furniture-aware camp paths

- Guard rounds and window watching avoid standing tiles occupied by chairs, stools, tables or counters. Counter-covered windows remain available to native escape traversal.
- Barricade workers choose an accessible side of a door or window and stand on that side before starting the native action. A temporarily occupied side is retried briefly; a blocked side reports a job failure instead of looping against furniture.
- The local standalone installer can recover its owned bridge after Steam restores a vanilla game launcher during a reinstall, provided the recorded bridge and backup still verify.
- The core suite passed 51 of 51 checks. A cloned-save live probe confirmed that Build 42's bar stool is recognized as occupied even though its surface-offset accessor reports zero.

## 0.26.28 - Shoreline expeditions and camp life

- Fishing expeditions now list confirmed loaded fishing banks instead of buildings. The selected bank is rechecked before departure and used as the route destination.
- Only the fishing leader needs a rod and bait to depart. Equipped teammates can also fish; ungeared teammates stay with the squad.
- Floor and wall planning now pass Build 42 the native container list it requires. Companion construction uses the same corrected list type, removing the repeated placement errors seen in the playtest log.
- Taking a meal out of the oven or campfire before the Chef collects it now closes that cooking job. The job used to retry the missing pot forever and refuse every cancel, which kept the Chef on duty, blocked role changes and stopped the camp from being abandoned.
- A Chef who cannot reach a supply, fridge or stove now reports the job as blocked instead of counting the attempt as progress.
- A worker carrying sorted items returns them to their marked storage after the area has reloaded. Until the next game load, cancelling that job, leaving duty and the night pause used to be refused.
- Companions reading skill-book volumes 2 to 5 get that volume's vanilla XP multiplier. Volumes 2 and 3 used a later volume's value, and volumes 4 and 5 gave none.
- A stray hit while zombies or hostiles are on a companion draws a complaint, not a strike. Strikes fade after six game hours without another hit, so occasional accidents no longer add up to hostility.
- The camp check-in activity has its spoken description again, which the source gate requires.
- A blocked base job used to retry every ten seconds forever. It now waits twice as long after each failure, up to ten minutes. After six failures in a row it stops and appears under **Stalled jobs** in the Base view with its reason and Retry and Cancel buttons. Gathering and production jobs keep their order's own controls.
- Base Watch keeps working when the game refuses to keep a dead resident's corpse loaded. That corpse is saved like any other, the Base tab shows a warning, and a dead leader is still replaced. The watch used to stop every update there, so it could never end.
- A tired angler goes to bed before fishing again. With outdoor work allowed at night, anglers used to fish around the clock.
- When a companion's strikes fade, the follow distance you had set before the second hit comes back, unless you have changed it since.
- Paging through the fishing-bank list on the expedition planner reuses one shoreline scan; **Refresh** scans again.
- Gameplay, core, UI and source regressions cover the shoreline, construction and base-job fixes above.
- Base work now keeps camp-only stair routes for building and returning indoors. Residents can find books, furniture, washing water, cleaning and tidying work, and leader check-ins on connected camp floors. The Chef's bounded kitchen scan reaches upper floors even in a large camp.
- Companions can drink from reachable sinks and wells on connected camp floors. TV watching can select an upstairs screen and keep the trip through the stairs instead of abandoning it mid-crossing.
- During downtime, a companion can turn on and tune a powered camp radio to a non-squad station, find a free seat in the same room, listen, and comment on broadcasts or silence. New Kentucky and dry Nordic noir lines cover the routine.
- A cloned-save base-duty run carried a plank from ground-floor marked storage to an upstairs marked container and then returned it downstairs through the real stairs. Gameplay tests cover cross-floor work, water, TV, radio, and a camp large enough to exceed the Chef's former scan cutoff. Corpse dragging remains blocked on stairs.

## 0.26.27 - Camp life playtest

- Base Watch can place an indoor base-duty companion in the second local view while the player travels, keeping nearby camp work loaded. The watched resident can be replaced if they leave or die; remote status and defense changes require a confirmed radio exchange.
- Anglers can fish from a marked camp area or on a fishing expedition. Native catches and fish sent to marked Food storage are covered by the gameplay harness; bank positioning and catches still merit a live playtest.
- Chefs can prepare salads, sandwiches, soups, stews, stir fry and pasta from real camp ingredients and tools, cook hot dishes on an oven or lit campfire, and store safe food in a powered camp fridge. A one-time **Cook me a meal** order delivers a dish to the player. The focused native recipe probe passed; full cooking and fridge delivery still need a live playtest.
- Tired residents can choose a bed before claiming another base job. They sleep for several game hours with gradual fatigue recovery; chair sitting now varies from 25 to 85 game minutes. Danger and new orders can interrupt rest.
- The Base tab gives policy toggles separate wrapped labels and On/Off buttons, shortens stock rows, and hides an old scroll panel before rebuilding it to prevent overlapping controls and tooltips.
- Camp, bed, stair and follower recovery paths received further fixes for failed furniture actions, stranded movement and stale restrictions. Automated regressions cover these paths; visually check furniture and stairs in a disposable save.

## 0.26.26 - Project A-Life coexistence playtest

- Camp work now pauses outdoors from 21:00 to 06:00 by default; workers head indoors and resume queued work in daylight. Base > Policies has a Work outside at night override. New saves and older saves both start with it off.
- Camp downtime can include window watching, gear checks, squad radio checks, tidying marked storage, cleaning blood with the game's native action, and towel-based weather recovery. Window watchers open closed curtains and wait for a free spot.
- Companions can watch a powered, audible TV during downtime, choosing a seat that faces the screen or standing in view. Skill shows and VHS lines award their normal XP and recipes to each actual viewer, and learned lines stay learned across saves.
- Companions borrow books from marked storage, read by chapter at camp or while travelling, keep progress across saves, and discuss books with one another. Eligible skill books advance their native reading multiplier.
- Blocked workers can approach the player to report a missing tool. Marked storage scans and verified deposits are improved, and a woodcutter can collect a dropped log from its walkable square.
- Player-led teams can opt into the expedition-style open-ground fan-out formation under combat orders. Narrow passages retain the trail formation.
- Repeated player attacks on a companion produce warnings, memories, distance, and eventually hostility. A badly hurt player can receive one ceasefire; attacking after it restarts the fight.
- Added companion Peek, Watch, and Steer controls on rebindable keypad 1, 2, and 3. Watch also appears in the companion context menu.
- Turning companions at 90% Knox progress can be offered bleach as an optional crisis outcome; they may refuse. Drinking uses a real carried item and native action.
- Build 42.21 construction recipe lookup is corrected so valid plans can be placed. The More menu removes obsolete tooltips on refresh.
- Near the end of Knox infection, companions develop a worsening shamble from 90% onward and occasionally groan while resting on a bed. The symptoms use verified Knox progress, preserving real injury animation and staying quiet for other illnesses.
- Companions have more to say during routine work, while following the player, and when engaging one or two zombies. New lines mix Kentucky references with dry post-apocalypse humor and add stressed, low and hopeful banter variants.
- Living Project A-Life NPCs use zombie-shaped game objects. LF now recognizes A-Life's ownership marker, so those NPCs are excluded from LF zombie threats, zombie combat targets, spawn danger counts and zombie context actions, while still blocking movement as people.
- LF leaves an ordinary zombie's target alone while A-Life's horde controller holds it, then resumes normal targeting after release.
- Nearby A-Life NPCs enter LF's neutral protected-person snapshot immediately, so companions avoid firing through them. They do not join LF's party, faction, combat support or relationship memories; dead, unloaded and stale contacts leave the list. Outside bystanders have their own bounded protection slots, so the LF ally limit cannot hide one farther down a firing lane.
- When A-Life's relationship API reports an NPC hostile to the player, a visible NPC becomes a human combat threat to recruited companions and leaves the protected firing lane. A direct native attack target is a fallback; ordinary A-Life combat activity does not imply hostility. A truce clears the threat, and the combat delegate rechecks stance before acting.
- Recognize A-Life's alternate actor ownership marker as well. When A-Life and LF hostiles are both visible, companions choose the closer human threat; a stale A-Life contact loses priority as soon as its truce is observed.
- A shell generation mismatch cannot borrow an older A-Life actor's hostile stance.
- Hostility checks use A-Life's in-memory actor lookup when available, avoiding a copied actor record on every combat decision.
- Gameplay and UI harnesses cover the classification and targeting paths. Test coexistence on a disposable save with both mods enabled; interactions between their separate native combat controllers still need an in-game check.

## 0.26.25 - Dismissal, basements and clean water

- Dismissing a companion now works. Its farewell walk was sent without a direction, so the mod's movement layer refused it and the dismissal failed with it. The companion now walks away from you.
- A dismissal is a player order: it ends the companion's short pause between actions, its own activity such as eating or reading, and any routine job, then lets it go. A companion on base duty stops its base job first, as leaving base duty does. A companion fighting or escaping for its life keeps its claim, and the dismissal is refused until that is over.
- A thirsty and hungry companion with no clean water in reach now eats its food. It used to wait for water first and could starve beside its own meal.
- A household asking for water no longer accepts a bottle of tainted or poisoned water as the clean water it asked for.
- Camp floors include basements. Stairs down from a ground-floor camp extend the camp to the cellar, and a camp made in a basement extends to the ground floor at the top of its stairs.
- Core and gameplay regressions cover each fix, and each new test was confirmed to fail with its fix reverted.

## 0.26.24 - Camp floors and companions who speak up

- A complete staircase inside the camp now extends the camp to the connected floor above or below, including stairs you build later once their tiles are loaded. The new area follows the camp rectangle and only covers tiles with a real floor. Remove it to stop the extension on that floor, or draw your own.
- Residents use marked storage on another camp floor, including from a standing tile just outside its boundary. A woodcutter can carry logs from a lumber area outside camp up or down the stairs to that storage. Body dragging still avoids stairs.
- Companions busy with something (reading, eating, base work, looting, treating someone) or pausing between actions now still call out a zombie they see, a walker they hear or a noise worth a word, and their "I know that one" recognition lines. When a quiet hand signal would have been the right warning, a busy companion stays quiet instead of shouting.
- A pinned companion always cries for help. The rationed last words sometimes refused, during their cooldown or for a survivor you have not recruited, and the companion then said nothing. The ordinary plea now covers those cases.
- A source check now fails the build if any voice line pool can no longer be spoken. Every other pool was confirmed reachable.
- Core, gameplay and static regressions cover the changes. The new voice tests were confirmed to fail with their fix reverted.

## 0.26.23 - Care for the patient

- A companion bandaging another person now faces and reaches toward the patient, using the game's own treatment pose. Self-care keeps the bandage animation; splinting also faces the patient.
- A completed treatment records the patient, body part, remaining bleeding, fracture and splint state, and health in the game log. This makes it possible to tell whether a companion dressed a bleeding fractured leg before splinting it. Dressing stops bleeding but does not itself brace the fracture or restore lost health.
- Excited, disappointed and gross scavenging reactions each have twice as many authored lines, with the same personality and mood variations.
- Core and gameplay regressions cover patient-facing animations and the order of bandaging and splinting a bleeding fracture.

## 0.26.22 - Abandoning a working camp

- A camp can be abandoned while its residents are working. 0.26.20 refused whenever a worker was in the middle of an action, which in a busy camp was nearly always. Each order's own cancel step stops that work again, as it did before.
- Farm work no longer blocks abandoning. A farmer's action stops, and produce or supplies it was carrying for the camp stay with it, since there is no camp storage left to return them to. A farm record whose carrier has died or no longer exists is written off after two minutes, so it cannot block the camp or its farm zone forever.
- If a cancel still refuses partway through, the camp is kept and you can try again. The work already stopped stays stopped, instead of 0.26.20's partial restore, which could leave an order marked as running while its work had already been dropped.
- Removing a farm zone waits only for jobs that will actually be cancelled. A busy job that just moves to an overlapping farm zone keeps going.
- Camp refusals are shown as sentences, and an unexpected one is shown in readable words instead of an internal code.
- The sitting-zombie warning is said once per zombie by one companion and follows the usual party warning cooldown. It no longer interrupts close combat or replaces a crowd or horde warning.
- Core, gameplay and UI regressions cover each change, and each new test was confirmed to fail with its change reverted.

## 0.26.21 - Reading where they rest

- A companion who finishes resting on a bed, cot or the floor with a book or its diary to hand stays where it is and reads or writes there, the same way it already did after sitting down on a chair. Without one it gets up as before, so a tired companion's rest is unchanged. Books on the camp shelf still need the companion to stand up and fetch them.
- A gameplay regression covers reading after a floor rest, and it was confirmed to fail with the change reverted.

## 0.26.20 - Camp cancellation safety and companion playtest fixes

- Abandoning a camp checks farm recovery, active worker actions and reserved builds before cancelling its first order. An unexpected later refusal restores the camp's orders, jobs and residents. Farm-zone removal plans every affected job before changing one and restores camp state if cancellation still refuses.
- Companions use the game's ordinary Rest path for beds. Furniture poses wait for the sit animation to settle, failed bed actions release their native owner, and nearby world recovery keeps companions at their last safe position instead of jumping to the player.
- Companion combat now recognises downed zombies, handles safer fence approaches, and attempts a last-stand attack or shove when a corner escape fails. Base woodcutting reaches its work tile, and posted companions reattach when their area loads again.
- The selected companion gets a gold overhead name. Core, gameplay and live-harness regressions cover the playtest fixes; bed pose and combat behavior still need a live visual recheck.

## 0.26.19 - Camp talk in the work zones

- Camp conversations now count the camp's logging, farm, burial and pyre areas as camp, not only the camp boundary. Two calm companions standing in the logging area now chat like residents at the core. Followers count too, as they already did inside the camp boundary.
- A gameplay regression covers two followers in the logging area, and it was confirmed to fail with the change reverted.

## 0.26.18 - Moving camp, recruits that scavenge, and talk on the road

- A camp can now be abandoned and set up somewhere else. **Abandon camp** is in the camp's right-click menu and at the end of **More → Base**, and always asks first. Running camp orders and jobs are cancelled through their usual paths, residents leave duty and stay where they stand, and the camp's zones, storage marks and plans are removed. Buildings and stored items stay in the world. While you are building something yourself, the camp is kept until you finish or release it.
- The **More → Base** zone list uses the same removal check as the right-click menu. A zone that cannot be removed says why instead of offering a removal that fails.
- New recruits start with **Scavenge when safe** switched on, following the existing default setting. Survivors carried their neutral "off" setting into the team, so the default never applied. Companions already in your team keep their current setting.
- Followers talk on the road. While you are walking, one nearby companion says something about every two minutes from a new set of twenty lines that vary by personality. Before, a follower had nothing to say unless you stood still for three minutes or reached a notable building, and the work chatter only covered companions with a job. Once you have stood still for 30 seconds, the existing idle lines take over.
- Production, gameplay and UI regressions cover each change, and each new test was confirmed to fail with its change reverted.

## 0.26.17 - Review fixes for stairs, seats and rescue

- A follower that reaches the foot of the stairs picked by the stair fallback now climbs them. Arrival at the stairs was measured to the tile's corner while navigation stops at its centre, so a follower arriving from the east or south was sent back to the same tile again and again.
- Stairs a follower cannot reach, for example behind a wall or a locked door, are dropped after twenty seconds of trying without getting closer, and the next loaded staircase is tried. Time a companion spends fighting or holding does not count.
- With no stairs in reach, the stair survey is not repeated every three seconds from the same spot. Fleeing and other urgent moves to another floor keep moving while a survey is still running.
- A companion coming down the stairs keeps its route until it is off the slope. The original goal used to take over as soon as its height rounded down to the lower floor, which cancelled the route halfway down.
- If the game's stand-up animation has not started after 2.5 seconds, or has not finished after 6, the companion is stood up directly. Before, every action waited for that animation indefinitely, including attacking and fleeing.
- Getting up from a cot or other one-tile bed holds the seat through the stand-up animation, as chairs already did. The bed path released the seat first and dropped the companion to the floor.
- Rescue picks the most urgent casualty the helper can actually treat. A critical player who needs a splint the helper does not carry no longer hides an ally whose bleeding it can dress.
- Companions rushing to a fight no longer pause at stair landings and blind corners. They still take turns at doors, fences and stairs, and a fighter waiting for one steps aside only after the usual 0.9-second wait, so two fighters no longer jitter back and forth in one doorway.
- The base menu offers to remove a zone only when the removal would succeed. Otherwise it says why: other zones depend on that area, or work is planned in it. A removal that is going to be refused no longer cancels the zone's farm jobs first.
- Decisions check whether a companion can treat someone at most once a second per patient, instead of a full body check and inventory search every time. The 0.26.16 window-opening fix is now protected against game API errors, and the API signature test covers the method that lets companions follow the game's own timed paths.
- Navigation, core, gameplay and UI regressions cover each change, and each new test was confirmed to fail with its fix reverted. The stair, stand-up and doorway changes still need confirming in a live playtest.

## 0.26.16 - Movement and interaction playtest

- Native path movement now faces its current waypoint and cannot reuse an old manual steering direction, which could make a companion moonwalk while looking southeast.
- Leaving a chair holds its seat position through the handoff into the native get-up animation and stops residual seat-entry movement first.
- Curtain downtime approaches an accessible interaction square and cools down a curtain after a stalled or failed attempt, avoiding repeated approaches to the same unreachable target.
- Core and gameplay regressions cover these changes. The chair exit and path-facing animations still need visual confirmation in a live playtest.

## 0.26.15 - Medical and stair recovery playtest

- Companions now offer wound treatment only when they can perform it, and helpers pinned by nearby threats do not repeatedly choose an unsafe rescue. Failed treatment reports its specific blocker instead of a generic no-action result.
- After repeated native cross-floor path failures, followers survey loaded stairs and approach a verified entrance before asking the game engine to cross floors. Expedition leaders use the same stair survey.
- Scheduled save staging has a longer bounded allowance for loaded companions and logs its phase and progress when a capture still times out. The previous complete save remains intact on an abort.
- Gameplay, navigation, core, release-sync, and installer regression checks cover the changes. A live playtest is still needed to confirm treatment, stair traversal, and scheduled saving in the reported save.

## 0.26.14 - Blueprints and a ten-point review

- Base construction is planned with a placement cursor. Drag a run of wall, place a door or floor, or plan a wooden barricade on a window or door; planned work shows as a blueprint ghost that companions build in stages. Right-click a blueprint to build that segment yourself, retry a blocked one, or cancel it. The Base view can hide the blueprints.
- A returning squad now finishes its trip when you are standing on a staircase. The arrival check compared every member with your exact height, so a squad settled on either floor of the stairs never counted as assembled. Members still have to finish their own stair transition first.
- Loot lines name compound items by their head noun: "a water bottle", "an ammunition box" and "a milk carton" instead of "some water bottle". A model number is read by its letters, as in "an M1911 auto magazine".
- A companion names its own broken tool as that tool: "The hand axe's done", not "A hand axe's done".
- The barricade placement preview draws an upright ghost for west-facing windows and doors. A false from the game's facing check was being read as unknown and drawn as north-facing.
- Restoring an infected companion no longer fails on a very long survival clock. Infection time is a 32-bit float in the game, and several in-game years in, its rounding alone exceeded the restore check's tolerance.
- Medical scoring searches a companion's inventory for a splint once per second at most instead of once per injured ally on every decision. A used splint stops counting at once.
- Construction messages are shown as plain sentences, such as "That is outside the camp.", instead of internal codes such as `build_outside_camp`.
- Tall-tale places carry their own preposition, so "in the woods", "on the road" and "at the gas station" follow the place data rather than a list of matched strings.
- A dialogue line that cannot be filled is reported through the mod's diagnostics instead of a bare console print, and a returning Search squad checks for a reunion with you twice a second instead of every frame.

## 0.26.13 - Expedition return and close combat playtest

- When two companions crowd a fallen zombie, the better placed fighter keeps the finishing lane while the other tries a clear flank or backs out of the narrow space. The friendly-fire check still blocks an actual unsafe swing.
- Search expeditions choose the nearest reached return-trail point by horizontal position even when the leader is upstairs or in a basement. A point is consumed only after the leader has fully reached its floor.
- Returns from upper storeys and basements stage one loaded stair transition at a time. The squad keeps the verified stair exit available for followers after the leader descends, and the leader may clear the lower landing while the team follows.
- Stair searches now resume in bounded decision slices instead of surveying the entire 25-by-25 area in one frame.
- Downtime washing skips dirty dressings protected as personal items or work cargo, checks protection again before replacement, and retains an ordinary dressing's favorite flag and custom name.
- A four-member cloned-save playtest took an exact item from an upstairs container, returned everyone to ground level, and released the leader view. Two earlier runs stalled at fractional stair heights before the final arrival check; other stair layouts still need playtesting.

## 0.26.12 - Companion care and voice polish

- Added 42 bandaging lines for minor wounds, serious wounds, and dressing changes, plus eight splinting lines. Companions speak when treatment animation starts for the player or another companion, with a short repeat guard.
- Restored companions now keep their saved survival clock before their Knox infection time is re-anchored. A fresh actor can no longer lower the displayed infection percentage when its new clock is younger than the saved illness.
- Companions now approach and animate first aid for the player's treatable wounds and unsplinted limbs. Applying a splint consumes a carried splint only after the animation and native body state succeed; urgent bleeding remains the first priority.
- Companions yield immediately when the player queues bandaging or splinting themselves, leaving the player's supplies and wound state alone.
- During downtime, companions make splints from clean strips and wood, and wash recovered dirty dressings at reachable clean water sources for reuse. Replacing a dirty dressing returns the used one to the helper's inventory.
- Dialogue now fills placeholders in one pass, skips lines with missing arguments, and capitalizes names and phrases that begin a sentence. Loot, broken tools, homes, tall tales, faction status, action answers, and retry times use grammatical phrases.
- Speech pools use printable ASCII where em dashes or a damaged character could display incorrectly. A render sweep and action-label inventory guard the lines.
- An intact expedition squad says one of twenty homecoming lines after its leader view is released. A casualty or failed release stays quiet.
- Upstairs Search returns now approach the stair landing before descending. Followers rejoin at the ground exit instead of holding old upper-floor trail slots, and the view handoff waits until every living member is fully downstairs.
- A stalled upstairs return tries another loaded staircase. Meeting a returning Search squad inside its destination now requires visible, accessible contact, including while its return waypoint is active.
- Looting uses the game's container-height pose for shelves, cabinets, boxes, corpses, floor items, and freezers. A failed native animation-status read keeps the item in its source container.

## 0.26.11 - Expedition travel stays outside the station

- The companion list now puts followers first, other recruited companions next, expedition members in a dimmed middle group, and unrecruited survivors last. The selected name and row edge are highlighted. The Talk portrait uses the game's full-body framing so it fits its panel.
- Search expeditions can request **Everything useful**. The leader chooses supplies from any useful category using normal carry and gear checks, and counts verified pickups toward the requested quantity. The mission review shows the selected supply category and item count.
- Travelling squads keep their movement state while the leader replans or waits for stragglers, so companions do not start indoor downtime between waypoints.
- Road waypoints require the leader to actually leave a building before they count as reached. Indoor exit routes can pass through a hall, but outdoor travel no longer cuts through an unrelated room.
- A squad flanking an outdoor leader chooses outdoor formation tiles. Departure diagnostics now record the selected target and travel mode for the next playtest.

## 0.26.10 - Split-view zombie sight and close combat

- Restored the native local-player sight pass for the companion leading the second view, so visible zombies can render there.
- Quiet squads now react before contact range, and armed companions strike when the target remains inside the weapon's native reach. Fast closing contacts still trigger defensive movement.
- Added a local playtest launcher that prioritizes the installed mod over older staged Workshop copies with the same mod ID.

## 0.26.9 - Seat ownership and vehicle transactions

- Urgent survival callbacks now require confirmed dispatch and cancellation. A queued escape can update its target while another action finishes, without extending its deadline.
- Downtime resources stay reserved throughout an active activity, including sits longer than the initial lease.
- Vehicle manifests find recruited followers after neutral registry entries and skip followers without a readable position. Boarding and exiting now respect rejected commit and verification transitions, with native seat rollback where needed. The ten fixes and their regression checks are recorded in `docs/0.26.9-ten-more-bugs.md`; visible vehicle and chair checks remain for a disposable-save playtest.

## 0.26.8 - Conversation and seating reliability

- Talk requests now take precedence over routine work, wait for movement ownership before speaking, and stop pursuing a player who changes floors or moves beyond speaking range. Nearby neutral survivors can be opened from their right-click Talk shortcut.
- Rejected command and hand-sign calls no longer appear successful when a service returns no acceptance. Distance errors display their limit correctly.
- Companions skip a seat already reserved by another companion instead of repeatedly selecting it. The ten focused fixes and verification evidence are recorded in `docs/0.26.8-ten-bug-audit.md`. The Talk and seating visuals still need an in-game playtest.

## 0.26.7 - Conversations that wait for people

- Right-clicking a nearby companion opens a dedicated Talk view for that person. The view groups ten choices by topic, shows identity and current context, and keeps a bounded transcript. Quick Follow, Stay, Regroup, and Retreat orders remain on the right-click menu; the full Orders panel is one click away.
- A conversation now begins when the companion reaches speaking distance. Speech and relationship changes wait for arrival. Danger, a new order, an unavailable partner, or a timeout interrupts the request with a readable message. The companion uses the same navigation and movement ownership as other actions.
- This branch also includes the combat and vehicle fixes accumulated since 0.26.6. The Talk flow still needs a live in-game visual check.

## 0.26.6 - Standing down beside a zombie they will not fight

- A companion no longer freezes with its guard up beside a zombie it will not fight. When combat finds nothing it may engage and the companion has nothing else to do, it is meant to stand at ease. That check compared combat's verdict with a timestamp taken at the start of the decision round; the verdict is stamped a few milliseconds later, so it looked like it came from the future and was rejected. The companion instead stopped, turned to the zombie and raised its guard every decision, shown on its card as `safety_guarded_hold:combat`. This affected every companion, not only expeditions. In 0.26.5 an unarmed expedition leader using the stealth style held like this for over a minute beside zombies 16 to 20 tiles away.
- An expedition leader keeps walking when a zombie comes within six tiles without attacking. The leader is its own anchor, and zombies near it were counted as danger to a player it protects; that lifted a stealth leader's combat above its next leg although stealth would not engage.
- A companion searching on its own task, such as an expedition leader at a Search site, keeps searching while combat has judged every zombie in view out of reach. Any visible zombie used to stop the search with nothing to replace it. A zombie within 4.5 tiles, an attack, or heavy pressure still stops it.
- Getting out of a car no longer logs a burst of errors, and companions who were in the car when the game was saved are placed beside it again. Since 0.26.1 every exit asked the game's door check about a seat that did not exist: the game threw and logged an error for each nearby tile, 74 per exit in a Riverside session, and no tile could qualify, so those passengers could not be placed. Placement ranks tiles by distance from the car again, and the search runs only when someone from that car is waiting.

## 0.26.5 - Expedition road connections playtest

- Road routes now follow T-junctions. The map draws a side street up to the edge of the road it joins, half that road's width short of its centre line, and the planner joined only streets whose lines touched, so most side streets were islands. In Riverside, Harbor St stops five tiles short of W Main St, so missions there failed with `NO_CONNECTED_ROUTE` or `INCOMPLETE_MAP_DATA`. A street end now joins the road it stops at when the gap is at most that road's half-width plus 1.5 tiles.
- A destination far from any mapped street no longer fails with `NO_EXIT_CANDIDATE`. The squad keeps to the streets as long as it can, then walks up to 100 tiles off-road at either end, up from 45, in the same loaded local legs as the final approach. Off-road distance counts three times road distance when the route is chosen, so the squad leaves the streets as close to the building as it can. The review names any off-road stretch of 25 tiles or more. A return from such a building starts with the same off-road walk; a road entry farther than 45 tiles is no longer refused just because its path is not loaded yet.
- Around an observed horde, an off-road stretch may now be as long as any other but must not pass through the horde; it was capped at 24 tiles.
- Replaying the planner on the game's street data from a Riverside base, a road route is now found to 88% of points within 200 tiles, up from 37%. The rest are more than 100 tiles from any mapped street; use **Head straight for target** there.
- Place labels and the base gathering progress line no longer show `?` where a middle dot could not be drawn.
- Still unverified in game: a live mission across a joined T-junction and a long off-road final walk.

## 0.26.4 - Expedition road routing playtest

- Expeditions now follow the map's streets by default. The review shows **Follow roads** or **Head straight for target**, with an approximate route length and the streets used. The street graph only picks targets; ordinary navigation still walks each loaded leg, including doors, collision, follower cohesion and the final building approach. Return plans a fresh road route from the leader's actual position, and a save/reload mid-mission rebuilds the route instead of storing it.
- The destination list covers every eligible building within 200 tiles of the leader, 32 per page. Dispatch rechecks the chosen building by its ID, so a building on a later page is sent exactly as reviewed.
- On a road the leader watches for zombies ahead. A group of more than three zombies per living squad member near the road section ahead makes the squad plan around that area, keeping the rest of a long street available. With no connected detour on the way out, or after three detours, the squad turns home on a route that avoids the group; on the way home it holds with a visible technical issue instead. The avoidance area and return intent survive a save/reload.
- A Search squad travelling by road no longer cuts through unrelated buildings. A straight-line trip that finds no outbound leg for 30 seconds turns home instead of standing still, and at the end of a return the leader walks to within four tiles of you before the team regroups.
- Companions sit on chairs and sofas instead of in the air in front of them. The seat entry point depends on the sit animation's own movement, which the companion actor had been discarding; it now applies that movement once while the native sit runs.
- Companions talk while they work or rest. Ambient and place remarks no longer wait for a companion to be idle, and a calm routine remark can come at most every 90 seconds per party during owned activities. Threats still silence them, and speech never moves or turns anyone.
- Still unverified: a live detour along a real alternate road, whether naturally spawned hordes are noticed in time, the corrected chair pose in game, and how often companions now speak in ordinary play. A four-member road mission to a site 180 tiles away and back passed in a cloned test save, including a save/reload during the return. Use a disposable save for expeditions.

## 0.26.3 - Expedition destination admission playtest

- Sending a squad to a map-selected building no longer runs a full loaded-tile route search on the UI button. The map footprint supplies an exterior direction; the moving leader checks the loaded approach on arrival and can choose a different side. A site that stays unreachable turns the squad home instead of starting Search inside an unverified building.
- This removes the `approach_no_loaded_path` rejection for distant or temporarily unstreamed destinations. The existing departure stall and complete distant-return playtest checks remain open.

## 0.26.2 - Build 42.21 compatibility playtest

- Retargeted the native bridge and mod metadata to Project Zomboid 42.21.0 after the new stable game patch. The bridge keeps its exact runtime and protocol checks so a 42.20.4 loader cannot be mixed with this build.
- Adapted 42.21's edge-selector door and window APIs and `List` return type for special objects. Global ModData save failures now propagate through the expedition handoff and world-exit paths. The companion-construction callback guard follows the game's typed Lua callback list.
- Expedition behavior remains experimental. The earlier Riverside departure stall and complete distant-return verification remain open; use a disposable save for mission tests.

## 0.26.1 - Expedition playtest

- Added an experimental Expeditions tab using configured squads. Choose an actual companion as leader, a nearby target building, Scout or Search, requested supplies, time before turning home, and a mission combat style. The leader occupies a second local view while the squad travels; departure does not require a radio.
- Added **Return immediately** to the player's equipped radio during an outbound mission. A powered, tuned radio on both the player and leader is required, and the order takes effect only when the native leader-side transmission is received. The active card does not reveal unseen team position or health.
- Companions now select safe downtime activities themselves. The Orders tab no longer has an Idle/Craft selector; legacy saved values do not suppress reading, rest, repair, or crafting. The playtest also improves movement ownership during scavenging and other short actions, and adds alternate approach positions for vehicle doors and blocked seats. Native vehicle boarding and the visible chair pose still need live checks.
- This is a playtest build. A three-member squad launched and accepted a radio return order in a disposable Riverside save, but departure from the crowded gas station was intermittent. A complete distant return, full team movement, and the remaining expedition acceptance gates are still unverified. Use a disposable save for expeditions.

## 0.25.30 - They load in wearing their own clothes

- Restored companions are now built with nothing on, so the only clothes you ever see them in are their own. 0.25.28 tried to hide them instead and did not work: the flag it used controls building alarms and the stats panel, not whether a character is drawn, so the group still loaded in wearing the survivor factory's outfits and changed in front of you. The factory's clothes are now taken off at the instant the companion is created, before it has been drawn once, and the saved ones go on immediately afterwards. A newly recruited companion still keeps the outfit it was created in -- it has no other.

## 0.25.29 - The inventory window stays open

- A companion's inventory no longer closes itself. The loot window rebuilds its own list of containers every time you turn or step onto a new square, from whatever it can find around you -- and a companion is a person, not a crate, so it was never in that list. The window quietly dropped it and fell back to the first container it did have, which is the floor. Companions are now handed back into that list as a proper container, with the companion's name on the button.
- Dragging an item into a companion's inventory no longer drops it on the ground. Same cause: turning to drag is exactly what makes the window rebuild, so the container under your cursor changed to the floor mid-drag.

## 0.25.28 - Nobody watches them get dressed

- Companions no longer appear in a stranger's clothes on load and then change into their own. The game builds a survivor from a randomly outfitted template, so for the moment between a companion being created and the mod putting its saved clothes, hair and skin back on, it stood there wearing whatever the template gave it. A companion is now invisible from the instant it is created until everything about it has been restored, and only then does it appear -- already dressed, already itself.
- That hide is a deadline, not a promise. If anything goes wrong while a companion is being rebuilt it shows itself after a few seconds regardless, because a companion you cannot see is a far worse problem than one you saw change its shirt.

## 0.25.27 - Eight from the review

- Companions genuinely cannot see inside a closed container any more. 0.25.26 said they chose by distance and room, but the old content-reading scorer still ran first and the new score was only added to it -- so the better hidden item still won. Choosing a container now reads nothing at all: the companion walks to it, opens it, and only then decides what to take. Looting a container takes one more moment than it did, because that is what opening it costs.
- Taking a shared container back works while a companion is using it. Turning off withdrawals, marking a container memorial, or unmarking it entirely stopped the next item only if the companion had not already started emptying it -- and every item it took renewed its hold. One permission check now answers for choosing, for continuing, and for the transfer itself.
- A useful thing behind a lot of junk is found. Container contents were read forty items deep from the top, every time, so a bandage at number forty-five did not exist and the container was written off as empty. Long containers are now read through across passes, and nothing is written off until all of it has been seen.
- A spare battery in a rucksack is taken out of the rucksack. It was being removed from the companion's pockets instead -- a call the game accepts and quietly does nothing with -- so the torch charged and the battery survived, every time.
- A flashlight or battery in a bag is found at all. The inventory search spent its whole allowance on loose items before opening a single bag, and it keeps no place in the queue, so a companion with a hundred oddments in its pockets and its only working torch in its pack had no torch, permanently.
- An unlit room is dark at noon. The measured light where a companion is standing could only ever talk it out of using a torch, never into it, so daylight outside decided a windowless interior and companions stood in the black with a working flashlight.
- Surplus nails and planks no longer outrank missing food and water. Making base material always worth carrying put it above a companion's own empty provisions, so an interrupted trip came home with spare timber and nothing to eat. It is still always worth taking -- just last.
- A long detour earned at one destination is no longer spent on the next one. The expanded route search that gets a companion round a building leaked into the following journey, which then searched far harder than it needed to.

## 0.25.26 - Somebody turn a light on

- Companions use the flashlights they are carrying. After dark, and in an unlit room at any hour, a companion holds a torch in its off hand and switches it on -- and puts it out when there is daylight again or the room it walked into is already lit. Weather counts, so a storm at two in the afternoon is dark enough and a clear evening is not, and the two thresholds are far enough apart that nobody strobes their way through dusk. The weapon hand is never touched, and a two-handed weapon leaves no hand for a torch.
- A flat torch gets a fresh battery. A companion with a spare puts it in, using the most-drained cell first and leaving the full ones for later, and it is a proper swap: if the game refuses the charge the battery is still in the bag afterwards, rather than quietly gone with the torch still dead.
- Batteries are worth picking up. They now count as crafting stock, which means companions gather them whether or not anyone is short of anything -- so there is a spare when a torch dies. Car batteries are not flashlight batteries and are left where they are.

## 0.25.25 - Empty the cupboard you opened

- Companions no longer take one thing from a cupboard and wander off to the next one. Which container to walk to was decided by reading what was inside every container in range and ranking them by the single best item -- so a companion knew the contents of a shut drawer, and after taking that one item everything was ranked again and a different container two rooms away usually won. A closed container is now judged from the outside only: how far away it is, and what room it stands in. Kitchens and pantries are a likely place to look for food, garages and sheds for tools, clinics and bathrooms for dressings.
- An opened container is finished before another is walked to. For a minute after a companion opens something, it keeps taking what it needs from that container rather than re-deciding after every item. A full pack, or nothing left worth having, releases it immediately.
- Crafting and building material is always worth carrying home. Nails, planks, thread, tape, scrap and wire are things the base can always use, so they are no longer capped by a personal carry target the way a third axe is -- a companion keeps gathering them while there is comfortable room in the pack, and stops well before there is no space left for food, water or dressings.

## 0.25.24 - The long way round

- Companions stop walking into glass doors. A player-built door, and several of Build 42's glass and sliding doors, are not the same kind of object as an ordinary door, and the check that finds walls deliberately ignores anything calling itself a door -- so a closed one was recorded as neither, and the way through read as open floor. They are doors now, and get opened like doors.
- Companions separated from you by a building will eventually go round it. Working out a route is given a bounded amount of thinking, and going round a house means searching away from where you are standing before coming back -- which is the last thing a route search tries and the first thing a small allowance runs out of. So they walked as close as the wall allowed and stopped. A destination that has defeated them twice now gets one properly funded attempt, which is enough to find the back door or the long way around. Reaching anywhere at all resets it, so one awkward corner does not make every later journey expensive.

## 0.25.23 - Twelve hours in, not back to zero

- A companion's Knox infection no longer resets every time you load the game. Infection progress is measured from the moment it started, counted against that character's own survival clock -- and a companion's body is rebuilt from scratch when a save loads, so that clock restarted at zero and the saved starting point was meaningless. Every companion came back freshly bitten, however long they had been carrying it. How far it had got is now saved, and put back where the new body's clock says it belongs. Saves made before this keep what they recorded, which is the best that can be had from them.
- Companions bin their rubbish. Scrap metal, dirty rags, burnt food and gear that is ruined past repair are now recognised as things nobody wants carried home: at base they go into general storage with everything else, and out on the road they are left on the ground rather than taking up space. A favourite, a keepsake and anything still usable are never touched.

## 0.25.22 - Ten from the review

- Companions notice a pack coming before it arrives. The forecast that was meant to spot zombies converging on the group was reading a measurement nobody ever wrote down, so an openly advancing crowd stayed filed under "visible, not our problem" until it was on top of them. Perception now measures how fast each contact is closing, and a companion walking toward a standing crowd is still not the crowd chasing anybody.
- Two companions attacking one zombie coordinate properly now. The check that sends the second one round the far side, or holds it back where there is only one place to stand, was skipped whenever the first attempt at a step had already succeeded -- which is most of the time.
- A fence or window between a companion and its target is a thing to climb again. The approach was being thrown away before it could reach the part that asks the router to cross it.
- Two companions are never sent to the same tile to retreat to. The fallback that picks a bolt-hole ignored the one another companion had already booked, and quietly took it over.
- One companion can no longer occupy both attacking positions on a zombie at once, which used to leave a phantom holder blocking a third from helping.
- A wounded companion nobody is treating is no longer overlooked because a different casualty is already being seen to. Helpers now skip anyone already in hands before choosing, instead of picking the same person, being turned away, and picking them again.
- A helper whose turn with a casualty lapses stops, rather than carrying on alongside whoever took over.
- Bandaging needs contact, not just closeness. Treatment could start through a closed door and finish on a patient who had walked away; both ends are now checked.
- Companions find weapons and ammunition past the first ninety things in their pack, and inside the bags they carry. A perfectly good weapon further down could be reported as no weapon at all.
- The startup line naming which world-noise events this install has now actually prints. It called the wrong function and failed silently, which is a poor thing for a diagnostic to do.

## 0.25.21 - The dead can still hear

- Companions react to loud noises they did not make. Twenty-six new lines across five kinds: a car or house alarm ringing until its battery dies, a horn somebody leaned on deliberately, a door losing an argument, a helicopter dragging the whole county behind it, and the general business of being too loud in a quiet world. One remark per companion at most, about the nearest noise, and never in the middle of a fight -- a street full of alarms should not become a street full of commentary.
- Their own signals stay quiet. A whistle is an instruction and a companion's alert is one of ours; neither gets commented on.

## 0.25.20 - Let them read the name

- A speaking companion no longer covers their own name. Build 42 puts the overhead speech bubble exactly where it draws a character's name, so the moment somebody said anything they hid the label telling you who was talking. Their lines now sit one line higher and the name stays readable underneath.

## 0.25.19 - One pair of hands

- Only one companion stops to treat a casualty. Every companion who noticed a wounded friend started their own separate attempt to bandage them, so the whole group dropped what it was doing and converged on one person. A casualty is now taken by the first companion to reach them and the rest carry on; if that one is killed, interrupted or wanders off, the next one takes over instead of nobody ever doing it.
- Two companions no longer wedge themselves into a doorway after the same zombie. Where there is only one place to stand and swing -- a doorway, a corner, the end of a corridor -- the second one now holds off and keeps its own way out, rather than walking into the same tile as the first. Standing on top of each other meant neither could act while the zombie was free to bite either of them; the playtest had two companions at the same spot to the decimal. With room to go round they still take a side each, and a friend being mauled is always worth crowding for.

## 0.25.18 - Get it off him

- Companions come to help the moment a zombie starts biting someone, instead of waiting for it to take hold. Help was only offered once a zombie had a companion properly grabbed -- but a bite begins before that, and during exactly the seconds when getting it off them matters, the victim did not count as someone in trouble. The zombie stayed an ordinary, low-priority target and everyone else carried on with what they were doing.
- A zombie that is busy mauling someone is no longer treated as already dealt with. Companions avoid piling onto a zombie a friend is already fighting, which is usually sensible, but the victim of an attack counts as having claimed their attacker -- so the one zombie that most needed a second pair of hands was the one everybody stepped around. Urgent help now ignores that.
- Two companions are less likely to crowd the same zombie while another one walks in free. Taking on a zombie somebody already has now costs more when there is an unclaimed one to deal with instead. Faced with a single zombie they will still both pile in, because there is nothing else to choose.

## 0.25.17 - Stand on the other side

- Two companions attacking the same zombie no longer shoulder each other out of their own swings. Both walked at the zombie's own tile, so both arrived in the same place, collided, and staggered -- and a staggered companion cannot attack, so the pair of them could stand there trading bumps while the zombie bit whoever it liked. The first one to commit keeps the line it already had and the second goes round to the far side, at its own weapon's reach.
- Nobody crosses ground they cannot see to get there. The far side is only taken when the way to it is provably walkable; otherwise the companion approaches exactly as it did before. Two companions already standing apart are left alone rather than shuffled about for the sake of it.

## 0.25.16 - Wedged in a chair

- Companions stuck on furniture get themselves out again. A chair, a flowerpot, a bin or a table takes up part of a tile without making the tile impassable, so a route is planned into it and the game's own collision stops the companion halfway in. Once there they could not move at all -- and because asking the game for a new route was the only thing being tried, they asked for a new route, failed, and asked again. In the last playtest one companion did that inside a chair for twelve minutes and another against a flowerpot for eighteen, neither moving a single tile. Repeated failures from ground a companion has not left are now treated as being stuck rather than as a routing problem, and the recovery they already had -- step aside, then escalate -- finally gets a chance to run.
- The log now says what a companion is wedged against. It used to record an unidentified obstacle and no object at all, which is exactly the case where naming the thing matters most. Being able to stand on the tile is unchanged; this only names the culprit.
- A door known to be locked is no longer handed straight back to the game's pathfinder. The memory of a locked door has only ever been consulted by the mod's own route planning, and the check that spots the door happens after the game has already been asked to route through it -- so a companion could rediscover the same locked door every seventy-five seconds against a memory meant to last ten minutes. One did exactly that, ten times at one door.

## 0.25.15 - A horde in sight is not a horde in the fight

- Companions no longer back away from two zombies because twenty more are standing about in the distance. Danger was one number that mixed the zombies which can actually reach a companion with every other one it happened to be able to see, and the retreat calculation multiplied that number by sixteen. Twenty idle zombies across a field pushed retreat up by a hundred and twelve points and pushed attacking down, without one fact about the fight in front of the companion having changed -- so they kited away from a pair they could comfortably have handled.
- What can reach them, what is coming, and what is merely in view are now three separate things. Only the first two decide whether the next swing is safe. What is merely in view still shapes caution, noise and route choice, which is what it was always good for.
- A pack that is genuinely closing still counts. Zombies observed moving toward the group, and expected to arrive within a few seconds, raise the pressure the same way a fight does -- so companions withdraw before being overrun rather than only after. Zombies that are simply visible, or that would take a minute to arrive, do not.
- Being surrounded now means being surrounded. It used to be enough for the escape search to return nothing while any two zombies were visible anywhere, so a search that had not finished yet could convince a companion it was encircled. Proven pressure from several sides is still an emergency, and having no way out with something already on you still counts against standing your ground -- just not as much as being genuinely surrounded.

## 0.25.14 - Hello is something you say once

- Households greet a visitor once per visit instead of once every twenty-two seconds. Standing at someone's entry produced a fresh hello on a timer, so "hello" was never a thing that had been said -- it was a thing that kept happening. A visit now begins when you arrive, survives stepping around the doorway or reopening the menu, and ends when you actually leave and stay gone; coming back is a new visit and gets a new greeting.
- A household in trouble tells you so instead of greeting you. An active shortage or illness replaces the greeting rather than being said alongside it, ordinary hellos do not resume underneath it, and the same crisis polled again is not treated as new just because it was rebuilt. A crisis that begins after you arrive is announced once, and one that resolves and later returns is announced once more.
- Households name what they are short of in plain English. A shortage said the internal category name, so a house short of water asked for "water" and a house short of building material asked for "construction". They now say clean water, medical supplies and building supplies.
- A household stays quiet while something closer needs attention, and says the line it owed you once it is safe. Warnings and arguments keep their own timing and are not affected.
- 96 new lines of dialogue across twelve existing conversations: the five relationship replies, encouragement and praise, the Wary, Tolerated and Trusted greetings, and the shortage and illness lines. Every one of them now has four new common lines and one written for each of the four personalities, so a brave survivor and a cautious one answer the same question differently.

## 0.25.13 - Started is not finished

- A companion carrying out a mercy or a self-sacrifice no longer has their crisis closed before the act happens. The native operation takes several steps and its first answer only says the attempt began, but that answer was read as "done" -- so the crisis was archived and its authorisation withdrawn while the act was still pending, and a closed crisis asks for no further attention, leaving nothing to finish it. It now ends on an observed death, as the other half of the same code already did.
- Interrupting a companion's drink or meal no longer cancels whatever else was queued behind it. Cancelling cleared the companion's entire action queue, including actions belonging to the base game or another mod, and putting our own borrowed cup back does not give them their place back.
- Companions sneaking no longer straighten out their own detour. A quiet route bends around a threat deliberately, but the smoothing that removes the tile-by-tile staircase only asks whether a straight line is physically clear -- so it could cut the corner the route existed to make, and walk them past the thing they were avoiding.
- Setting off early no longer aims a companion through someone standing in the way. The guard added last time asked a question about walls and furniture, not about people, so a companion or a zombie on otherwise open ground did not register at all.
- A door that is removed or replaced no longer keeps blocking the doorway it used to be in. The record of a blocked door asked the door it remembered how it was doing, which a removed door can still answer, rather than asking what is standing in that doorway now.
- Fixed a failed group-passage hold being reported as success, and fixed thirteen more places with the same mistake. In Lua, `x and nil or y` always produces `y`, so an expression written to mean "nothing when x, otherwise y" never produced nothing: a retry was scheduled for an owner that had run out of attempts, a quarantined record was queued for immediate retry, a successful production link still recorded a blocker, and a healthy startup still carried a failure reason. The pattern is now refused by the test gate so it cannot come back.
- Exiled survivors no longer walk at a tree. The destination was checked for being outside the camp but not for being somewhere a person can stand, and exile does not get the nudge-aside repair that ordinary movement does, so the same blocked square was chosen again on every attempt until the outcome timed out.

## 0.25.12 - What the door knows

- A locked door a companion cannot open is remembered for as long as the room behind it again. The specialised handling sets that memory deliberately, but the general failure handling runs immediately afterwards for the same doorway, knows nothing about it, and was replacing ten minutes with the ordinary few seconds -- so the fix from 0.25.8 only held when the two happened to disagree about which doorway it was.
- A door the player opens is usable again at once. The record of a blocked doorway was consulted before anything looked at the door itself, so a companion could refuse a route through a door you had just opened, or one they had since found the key to, until the record ran out on its own. A door that genuinely has not changed still keeps its full memory.
- Companions sneaking no longer set off toward the danger they are working out how to avoid. Heading for the destination while the route is still being planned uses a straightforward "is the ground clear" test, which knows nothing about where the threats are -- and a quiet route is being planned precisely to go around them. They now wait for it, as they did before.
- Heading off early no longer aims a companion through someone standing in the way. A crowded tile is priced rather than forbidden, which is right when a route can weigh it against going round, but there is nothing to weigh it against when walking straight at it.
- Companions no longer decide there is time to clear a window's glass when a zombie is two tiles away. The threat list is ordered by how much each one matters -- attacking, hunting, visible, breaking in -- not by distance, and only the first twelve were measured, so twelve distant attackers could hide a close one. The whole list is measured now.
- Companions dragging a body, or working inside a camp, are no longer sent between floors by a route that cannot be checked. The floor-to-floor handoff gives the whole move to a sheet rope or to the game's own pathfinder, neither of which can show where it went in between -- so a dragged body could be taken up a climb it is not allowed to make, and camp work could leave its area.
- Exiled survivors actually leave. Exile walked them a fixed distance from the camp centre, which stopped being outside the camp as soon as the camp was enlarged, so they crossed their own base, arrived, and the exile was recorded as done with nobody having left. The destination is now chosen against the camp's real boundary, and an exile that cannot leave is recorded as a failure rather than as a departure.

## 0.25.11 - Six from the review

- Companions no longer report a reachable destination as blocked after walking a partial route to its end. A partial route is a promise of more planning, but reaching its last square left the spent route in place, and planning refuses to start while a route exists -- so the request fell through to the failure path and called the destination blocked, having just done exactly what it was told. The spent route is now cleared and the rest is planned from wherever they actually got to.
- Companions no longer walk at a closed door, a window or a fence while their route is still being worked out. The test used to decide whether the way ahead was clear was the one that asks whether a route may cross an obstacle, and a route may cross all three by opening, climbing or vaulting them. Nothing performs that interaction for a companion who is merely heading in the right direction, so they walked into it. Pushing through undergrowth is still allowed, which is what that shortcut was for.
- Workers no longer step outside their work area while their route is being planned. A camp is a union of rectangles, so the straight line between two squares inside it can pass outside in the middle. The real route obeys the boundary square by square; the head start did not check it at all.
- A companion told to wait again after setting off early is now actually stopped. One flag recorded both "the old movement was cancelled" and "the companion is standing still", so once it had been sent off, the request to hold it declined to do anything, and the movement ran until the bridge's own input timeout ended it.
- Following companions stop discarding their own route planning. A search is identified by where it started, and a companion that sets off early is deliberately no longer there -- so moving one tile while the leader moved one tile threw away a search that was nearly finished, and started again. The search now keeps the square it was planned from as its identity.
- A dressing whose consumption fails no longer cures the wound anyway. Bleeding was stopped before the bandage was taken from the inventory, and the rollback restores the dressing but not the injury, so a failed treatment could leave the patient healed and still holding the bandage. The bleeding is now the last thing to change, after everything that can still fail has succeeded.
- Fixed a route that succeeded recording a failure alongside itself. `path and nil or fallback` always evaluates the fallback in Lua, because the middle value is false.

## 0.25.10 - The bleeding stops

- Bandaging a companion now stops the bleeding, which fixes a companion who bandages all day and never runs out of dressings. Applying a dressing went through a setter that only marks the wound as covered; the bleeding underneath carried on. A wound that is still bleeding cannot close, so it soiled its dressing, was dressed again, soiled that one, and so on for the rest of the session -- and because the injury never resolved, the companion also read itself as wounded and untreated for ever, and scavenged for medicine at the highest priority it has. That is why their pack refilled to five bandages as fast as it emptied, with no clothes torn: they were looting dressings, endlessly, for a wound that could never heal. A dressing now does what yours does.

## 0.25.9 - As far as it can get

- Companions no longer stand still when they cannot work out a whole route. Deciding a path is given a bounded amount of thinking, and a search that used it all reported no route at all -- so the companion waited, the identical search ran again seconds later, and nothing moved. The 25 September playtest caught one doing that with its destination barely three tiles away, because the ground around that destination is enclosed and the search spent everything proving it. A search that cannot reach the goal now hands back the closest ground it actually reached, so the companion walks as far as it can prove and the next attempt starts from there. A destination that is genuinely walled off ends with them standing at the nearest point to it rather than frozen where they started. A route that would gain nothing is still reported as a failure, and `navigationPartialRoutes` turns the whole thing off.

## 0.25.8 - The door stays shut

- Companions no longer freeze in front of a locked door, working out the same impossible route over and over. A door a companion cannot open is remembered as shut, but only for a few seconds, while the room behind it is remembered for ten minutes -- and replanning comes round slower than a few seconds, so every attempt rediscovered the same locked door and spent its entire allowance of thinking proving there was no way through. In the last playtest one companion did that against one door for minutes on end, going nowhere. A door that will not open is now remembered for as long as the room it closes, so the next route is planned around it from the start.

## 0.25.7 - On the record

- Companions in a fight no longer walk into fences and windows and keep walking. Combat steers by feeling a short distance ahead -- less than half a tile -- which never leaves the square they are standing on, so the tile edge where a fence actually sits was never examined and the game's own clearance check does not mention one. They now look at the edge they are about to cross, and when the thing between them and their target is something a person climbs, the approach is handed to the router that knows how to climb it instead of being reported as a dead end.
- Companions walk through woodland instead of shuffling a tile at a time. A short step was allowed to skip route planning only if it cost no more than bare floor, and no step among trees ever does, so every tile of a follow paid for a full search that ran out of thinking before it finished. Pushing through undergrowth no longer counts against that test; a fence, a crowd or a remembered failure still sends the step to the planner as before.
- Fixed the closest threat being misreported in the log. The list a companion keeps is in the order it swept the ground, not by distance, so the record named whichever danger it happened to notice first -- a companion being bitten by two zombies was written down with its nearest threat 24 tiles away. It now reports the closest one, which is what it always claimed to be.
- Companions no longer spend their days re-dressing the same wounds. A bandage's life is the dressing's own quality plus the First Aid of whoever applied it, but only the dressing counted here, so a companion's bandage went dirty two to four times faster than yours doing exactly the same thing with the same item -- and a trained medic got nothing at all for the training. Their skill now counts, as it does when you bandage them yourself.
- Companions now record what they decided in a fight. Combat only ever wrote to the log when it refused to do something, so a companion that swung and a companion that never tried left the same trace -- nothing -- which is exactly the question a death raises. Refusing a target now records how many it was weighing, how close the nearest one really was, which weapon it held and the reach that weapon gives it; attacking records that it attacked.
- Companions start heading your way while their route is still being worked out, instead of standing still until it is finished. They only walk ground they have already proved open, only a few tiles, and wait exactly as before when the way is not clear. `navigationProvisionalStepping` turns it off again.
- Companions clear the glass out of a window they have just smashed, instead of climbing through it. A smashed window reports itself destroyed, and the general "can I get through this opening" test treats destroyed as open, so the decision never reached the part that deals with glass. They now decide about glass first and only accept the cuts when something is close enough to reach them before they could finish clearing it.
- Companions set off sooner in dense woodland. Deciding a route was allowed a fixed number of steps of thinking, which is about right in the open, where a route costs roughly one step of thought per tile. In forest most of the neighbouring ground is trees, so the search has to wind, and a companion nine tiles away could use the whole allowance without reaching you -- then stand there while the attempt was handed to the game's own pathfinder and failed. The allowance now grows with the ground a route may have to cover, and a search that merely runs out is given one more attempt with room to finish and with undergrowth treated as cheaper to push through than to walk around. A search told to use a specific allowance still gets exactly that.
- The mod now says which build it is when it starts, in the log: release, bridge protocol, game version, save schema, and whether companion actors came up. The same mod id can be installed twice at once -- a local build and a Workshop staging copy -- and the game picks one of them, so a log that does not name its own build cannot be read against the right source.
- Companions' weapons make a noise when they connect. Build 42 plays a weapon's impact sound only for the local player, so a companion's shovel landed with the wet noise of the zombie and nothing of the shovel -- the flesh belongs to the victim, and that part was never gated. The same gap silenced their swings and gunshots and was closed for those; this is the last of it. Firearms are left alone, since a bullet's noise is its impact.

## 0.25.6 - Through the woods

- Companions no longer report a routing failure as an obstacle they cannot identify. Three quarters of the navigation records in the last playtest said only "unknown", because a failure to find a route at all was filed the same way as walking into a fence -- and it then blacklisted the perfectly good tile it had been trying to step onto. A route that could not be built is now recorded as exactly that, and leaves no mark on the tile.
- Undergrowth counts as vegetation. Only trunks were ever considered, so a companion pushing through bushes and hedges reported an unidentified obstacle; seven records out of a hundred and seventy-one named vegetation across a session spent entirely in woodland.
- Trees added by other mods are recognised as trees. Detection stopped at the map's own tree flag, and a tile mod that supplies its own trees does not always raise it, so a modded forest could read as open ground to everything that avoids trees.
- Navigation records now name the route a movement took, what the game's own pathfinder did with it, and the destination the companion was actually trying to reach -- not merely the step that failed. Without those, a companion stranded on the floor above looked identical to one walking into a wall.
- Stopped a looted container spamming the log with exceptions. A world object removed from the map between the moment a companion picks it as a scavenging target and the moment it walks over keeps its reference but loses its square, and Build 42 reads that square without checking it, so asking the container where it is threw every time. Nothing broke -- the attempt was already caught and abandoned -- but each one cost a full crash report in the log. Containers, and every other world object we measure a reach or a route against, are now located through their square, and one that is no longer anywhere is simply out of range.
- Fixed companions getting stuck in dense forest. Recovery from a blocked step escalates through stop-and-replan, lateral clearance and finally a terminal hold, but the attempt counter was reset by any movement over a fifth of a tile -- and a companion shuffling against a thicket is moving. It stopped, replanned, shuffled, zeroed its own progress, and started over; the 21 September playtest shows one companion replanning the same square twenty-four times without ever reaching the later recovery steps. Recovery is now anchored where it began, so only actually getting clear of that spot counts as having solved the problem. A genuinely new destination still starts a fresh attempt.
- Companions now start walking in woodland instead of standing still first. Deciding a route asks whether a square holds a tree for every neighbour of every square it considers, and each of those asks again for its own eight-square tree clearance, so the same squares were re-read dozens of times in a single planning slice -- enough to spend the whole frame budget and push the search across many frames while the companion waited. Those reads are now shared within a planning pass and cached briefly between them, exactly as the vehicle clearance beside them always was.
- Fixed infection crises growing a save the mod could write but never load, which silently stopped the whole camp being saved. An observation row was kept for every survivor ever examined and nothing ever removed one, and an authorized mercy or self-sacrifice kept its authorization after the act was over -- a state the loader refuses. Either one made the crisis subsystem fail its own export, and a failed export aborts the entire mod save, so companion, camp and faction changes from then on were never written. Observations are now pruned by age and count, finished crises are compacted, the copy budgets are derived from the limits the mod enforces, and saves already written with the stale authorization are migrated instead of rejected.
- Exiled survivors no longer wander back into camp. Exile walked the companion out of the base and then stopped there, leaving the Follow order it still held to take over again, so the player could watch the exile stroll home. Exile is now a standing verdict that bars camp duty and holds the survivor where they went, while the order they had is kept untouched -- ending the crisis gives it straight back.
- Fixed bitten survivors past the companion cap never being noticed. The crisis scan always examined the same first few entries of the registry, so a companion sitting behind households and camps in registry order could be bitten, turn and die without anyone ever reacting. The scan now takes the same amount of work per pulse but rotates through everyone.
- Fixed a replacement character inheriting the previous one's infection crisis. Every character in a world answered to the same identity, so a dead character's retained crisis was returned as the newcomer's own and their first bite could never raise a crisis. Each character now carries its own identity, and a predecessor's record is retired under theirs.
- A crisis that starts from symptoms no longer invents a bite nobody saw. Opening a crisis at 20% infection recorded a fresh bite and marked every survivor in sight as an eyewitness to it, so the record could claim zero bites and eyewitnesses at the same time and hand later decisions certainty nobody had earned. Symptom-discovered crises now start from the symptoms and wait for a real disclosure or examination.
- Assigning an objective the companion had already met no longer pays for it. "Keep clean bandages ready" with two clean bandages already in the bag completed on the next audit and paid its bond and morale again every time it was re-assigned. Fulfilled objectives are no longer offered or accepted, and a personal goal the player promotes is now preserved properly -- it survives the next assignment and comes back exactly once, without being paid for twice.
- Camp books are no longer checked out against a stale reserve. A companion chose a book from across the room and took it a walk later without re-reading the shelf, so a copy that had meanwhile become the reserved last copy still left the shelf. The storage registration, reserve, quantity and personal protection are now all re-read at the moment the book changes hands.
- Companions no longer wash through a wall. The washing gate compared plain distance, and the square on the far side of a wall is closer to a sink than the square in front of it, so a companion could spend the camp's water and clean themselves without ever reaching it. Every wash start and every wash commit now uses the same reach rule the rest of the mod uses for containers and doors.

## 0.25.5 - The weather is holding

- Fixed a whole camp being stuck on "Infection crisis" with no way out. A resolved quarantine or exile never recorded that it had been carried out, so the bitten companion kept the highest decision priority for the rest of the session and never returned to ordinary work; only "watch" released anyone. Outcomes now complete when the companion reaches quarantine or leaves the base, and complete anyway after a bounded window so an unreachable quarantine tile can never cost you a companion. The Base panel keeps its outcome buttons after the group has voted, so you can overrule the verdict, and a new "End crisis and return to normal duty" action clears the restriction outright -- which arguing for watch does not, since base jobs are refused under both the watch and quarantine restrictions. Only an authorized irreversible act stays final.
- Stopped food poisoning from reading as a zombie infection. Build 42's `getApparentInfectionLevel()` returns the maximum of zombie fever, zombie infection and food sickness, so a companion who ate bad food reported "Knox symptoms" with a rising percentage, escalated crisis deliberation, and could speak its turning last words while free of the virus. The real infection progress is now derived from the native infection clock, and the apparent value is kept separately for anything that only means "looks ill".
- Added `[SurvivorCompanion][crisis]` debug logging for crisis open, resolve, outcome completion and release. The infection-crisis subsystem previously logged nothing at all, so the most disruptive event in a camp left no trace in the debug log.
- Closed the residual ownership risks from the 0.25.5 review. Because Kahlua ignores Lua's weak-table mode, supervisor state only disappears through the explicit release path, so the removal-quarantine route now releases action ownership before marking a record inactive (honouring the vehicle-board commit exemption), and the main-menu boundary reports any orphaned supervisor state and clears only actors the registry has already retired. An action owner whose rollback can never be verified is no longer stuck for the rest of the session: after its bounded retries it is force-released once, but only after a grace window and only while no native action still owns the body, and the failing owner takes a retry backoff instead of immediately re-quarantining. Urgent survival work dispatched while another action was starting is now reported as a deferral rather than a refusal, so the interrupted work retries on the next pulse instead of tearing down its target or falling through to a lower-priority behaviour. The support report names the stuck resource and the quarantined owner instead of printing only a count.
- Moved the private-diary context menu into the bootstrap install transaction. It previously acquired its global event hook at module load, outside the transaction, so a failed startup could not roll it back and teardown left it behind. Modules reached by name at runtime are now part of the startup contract, so a partial load fails bootstrap closed instead of failing later at the first call.
- Fixed companions timing out while taking chairs, sofas and beds when Build 42 kept their final facing turn pending. Furniture entry now gives the native turn a short bounded settle before starting the stock pose. A completed sit becomes a passive posture, so reading and private-diary writing continue in the seat instead of being rejected as competing actions. Tired companions prefer usable furniture and, when none is available, take a bounded rest on the floor before standing again.
- Filled the previously empty `steady` dialogue mood with dry understatement across work reports, scavenging, wall climbing, farming, production, and idle banter. Added low-mood noir observations for weather and time, hopeful civil-defense cheer for corpse study and notable places, and a brave-plus-steady gallows register after confirmed kills. The gallows register is removed while another threat, player danger, or an overrun retreat remains active; tactical kill confirmation still speaks normally.
- Fixed an action cancellation callback error permanently trapping a companion and its reservations when the owner supplied no rollback verifier. Verified rollback owners retain their bounded recovery path; legacy owners now fail cleanly and release the actor. The faction trade catalog also uses the same complete household-reserve scan as barter, while farming shares one harvest-reconciliation path and one water-source predicate.
- Fixed the 0.25.4 playtest regressions in movement and interaction. Scavengers use one continuous nearest-container route again, adjacent reach is measured from the container tile centre, and a late reach rejection may legally return from settling to approach. Ordinary turning is no longer recorded as an unknown collision. Explicit room checks no longer run the automatic doorway sweep too, and an open door threshold is replanned instead of blacklisted as a closed door.
- Fixed bed rest, clothing appearance and the production creator. Bed entry now has one tracked native action, a bounded entry phase, verified arrival and exact cancellation/get-up cleanup; status answers call it bed rest instead of an "unfinished action." Worn item texture, model choice, decal, hue and tint now survive save/load alongside the item and slot. Changing logging to graves invalidates the production-panel structure immediately, so the dependent selectors rebuild with grave options.
- Open-terrain crowding now tries a silent lateral step before asking another resident to move; spoken clearance remains available for a sustained obstruction and faster at real chokes. Remote visible zombies may be reported without triggering the freeze signal, and the outdoor-valid last-words line no longer asks someone on a road to open curtains. Unknown survivors no longer home in on an unseen player merely for being inside the encounter radius, and encounter teardown refreshes the engine's speech-display flags so expired strangers are not retained as ghost speakers.
- Vehicle manifests now give boarding approaches a realistic group-sized deadline and continuous locomotion. Boarding completion, failure and cancellation also write a per-companion diagnostic with the assigned seat and terminal reason for the next playtest.
- Fixed the remaining log-audit failures before release. Active bed rest, washing and other downtime now keep their decision ownership and are polled to completion instead of being cancelled by an ordinary follow/stay pass; bed posture is classified as furniture rather than an unknown stuck collision. Scheduled saves count actual staging work instead of time spent deferred by the frame budget, and restart a bounded fresh snapshot after one-time registry, vehicle, diary, work or trade churn while retaining the last complete document under perpetual churn.
- Added a controller-level vehicle roundtrip regression: an automatic follower must board its assigned passenger seat through the real vehicle transaction and exit cleanly when the player leaves the stopped car.
- Added a four-piece furniture harness for a bed, sofa, bar stool and chair. It verifies Build 42 discovery, adjacent approach, native sit/bed dispatch, action ownership and cleanup for every piece; chair-valued `BedType` properties are no longer mistaken for beds.

## 0.25.3 - A camp with voices

- Added relationship-earned combat control. Trust and bond now contribute a bounded term only to player-requested Focus attacks. Repeating Focus on the same live zombie within four seconds creates one costly push episode; it spends morale and relationship stress once, cannot override a missing escape or healthy support, rewards a verified pushed kill, and records lost health as an injury outcome instead.
- Added player-assigned personal objectives to the companion context menu. An assignment overlays rather than deletes the survivor's self-chosen goal, uses the established objective progress and completion paths, and restores the personal goal when the requested objective finishes.
- Added an off-by-default, actor-capped native vitals probe and companion interior narration. Native environmental stress rising while the player stays calm can produce sound dread; panic speaks only on onset/recovery transitions; smokers can mention native nicotine withdrawal. Deaf actors suppress sound dread, combat refusal wins the speech window, and none of these flavor signals enters relationship stress or AI decisions.
- Added earshot-level anti-repeat memory for shared combat, danger, and hand-signal lines. Nearby companions filter common lines against one bounded party history as well as their own history, while voice/mood lines stay personal and small pools always retain a fallback candidate.
- Expanded the high-frequency `combat.kill` common pool from eight to twenty lines and raised combat's per-topic recent window to seven without increasing bark frequency.
- Added transition-only spontaneous hunger, thirst, and fatigue dialogue at noticeable, serious, and urgent native-stat thresholds. Announcements wait through danger and long actor cooldowns, do not repeat every tick, and remain separate from direct status answers.
- Added bounded farming remarks for plot preparation, sowing, watering, harvest, crop loss, crop disease, and missing tools. Deterministic chance and actor/party cooldowns keep the field quiet, and speech never gates a native farm action.
- Added brave, cautious, caring, practical, and stressed variants to every existing `stress.minor.*` and `joy.*` topic so emotional behavior sounds like the survivor expressing it.

## 0.25.2 - Through their eyes

- Added **Peek**, the first player-control work package. Select a companion in the roster and hold Left bracket (rebindable) to ease the camera toward them; release it to return to the player. It works with the panel collapsed, stays on the same floor within the 16-tile loaded-area bound, and preserves normal right-click aim lean. It never moves control, player slots, the player singleton, or the camera character, so the player's body remains active and vulnerable.
- Added a version-pinned bridge-9 camera-offset contract with a real Build 42 signature/exposure test. The Java boundary rejects non-finite coordinates, clamps the offset radially to 16 tiles, and clears only the deferred view offset on release or teardown.
- Added supervised cursor **Steering**. Hold Right bracket (rebindable) to walk the selected companion toward loaded ground under the cursor, or combine it with Peek to direct a scout from their view. Steering uses the ordinary collision-checked movement facade and a player-priority action token; lower-priority work cannot overlap it, protected native actions can refuse it, and combat-rescue or survival ownership preempts it cleanly. Key release, selection change, unloaded cursor ground, ownership loss and world teardown all release the control without stopping a newer owner.
- Added the mouse control path and WP-D orders. Right-click a nearby companion and choose **Watch** for a persistent camera view; right-click anywhere and choose **Stop watching** to ease back to the player. **Guard here** anchors the selected companion to the clicked loaded square. Right-clicked zombies can be marked **Focus on this zombie** or **Leave this zombie alone** for twelve seconds. These instructions add a bounded positive or negative target score and a short focus commitment, but never bypass line of sight, doctrine, action safety, Hold Fire, or overrun refusal; immediate danger overrides avoidance, and an unsafe player-requested attack is refused out loud.
- Farming and logging now use multiple marked work areas without manual area micromanagement. The bounded farm audit rotates across every Farm area and chooses the highest-priority operation it sees. A new Fell trees order automatically selects the Lumber area with the most visible, uncommitted standing trees, balances existing logging commitments, and breaks ties by stable area id; explicit saved area assignments remain compatible.
- Companions now explain an autonomous combat refusal with the actual dominant reason from their overrun calculation: immediate attackers, pressure from several sides, exhaustion, wounds, poor footing, a blocked escape, tight indoor space, no usable weapon, a failing weapon, or an empty firearm. Categorical danger still outranks the score, support can only lower risk, and the decision remains deterministic. Only the speech is occasional, with long per-companion and party cooldowns; a specific refusal replaces the generic retreat bark and keeps the same real sound consequence.
- Hardened the new farming lifecycle after an external transition-level review. Audits no longer reclaim supplies from active workers; walking and looting are no longer mistaken for completed returns; selected water sources survive the approach; harvest cancellation stops its native action; saved harvest output remains tied to the original worker and is recovered even when the plant object has vanished; receipt recovery rotates fairly; overlapping Farm areas share one physical-plot reservation; seed reserves are rechecked at the moment of harvest; and invalid cursor steering no longer acquires, cancels, stops, or writes a halo every frame.
- Closed ten more review findings around ownership and long-running camp work. Player steering now excludes ordinary decisions and farm startup; failed rollback cleanup stays quarantined and retries instead of releasing resources or admitting a successor; steering only releases its actor after the stop is verified; disabled Peek and Steering bindings stay disabled; Watch follows a same-id replacement and ends when its subject is gone; productive farms share maintenance time fairly; removed Farm areas stop reserving stale plots; large storage and seed scans resume past the first 80 items; metal barricades correctly require a fueled blowtorch; and Guard here respects the selected floor.
- Hardened the earlier review fixes themselves. A rollback quarantine now blocks the former owner's transitions, reservations, completion, failure, movement, and ordinary decision pass until cleanup is verified; a throwing Peek or Steering binding lookup cannot silently activate the default key; resumable farm scans restart when any marked container is replaced or resized; and a refused native camera reset remains an explicit retryable teardown obligation instead of reporting false success.
- Closed the remaining external-review gaps in group orders, farming and production recovery. Group Guard and duty changes now commit resident state atomically without erasing temporary stays; interrupted saw work starts a fresh bounded attempt instead of polling a dead action; completed irreversible work is reconciled before cancellation; saw and harvest output attribution uses stable item identities that survive save/load and scans complete inventories, including nested bags; harvests only enter deposit-enabled storage; consumed sow receipts stay terminal; and seed selection counts the full eligible stock after protected items and storage reserves.
- Closed ten additional camp-work races from external review. Expired active jobs are reclaimed only after the former worker is proven idle; off-shift guards can take ordinary chores; cancelling a build removes its exact accepted native action; night- and threat-blocked farm retries start with fresh runtime state; harvest receipt pressure pauses and resumes without losing later output; tree workers reserve the remaining shared quota before starting a chop; production cargo is protected from unrelated construction; corpse-drop cancellation settles without starting burial; harvest checkpoint writes invalidate an in-flight save; and production tools are found and staged from carried bags.

## 0.24.2 - Camp has a pulse

- Added autonomous farming. Mark an existing plot as a **Farm area** (inside camp or within the same 30-tile work band as lumber) and a **Farming supplies** container; on-duty residents use Build 42's real plow, sow, water, compost, cure, harvest, and water-filling actions. They preserve seed reserves, replant only existing plots, prefer seasonal food crops and tainted or rain water, return borrowed supplies, and store the harvest. The new Farmer role is strongly preferred and performs farm actions 40% faster while real Farming skill alone controls yield.
- The Job Creator now asks whether collected corpses go to a burial ground or a pyre, then offers only matching zones. Grave workers leave shovels in marked storage while hauling, borrow one only for digging or filling, and return that exact shovel to its original container when finished or interrupted. Marked-storage failures are shown on the production order instead of becoming silent retry loops.
- Companions can now ask another idle companion blocking a route to move -- including a spoken “get out of my way” line -- and the recipient paths to a safe nearby clearance tile rather than waiting for the requester to collide repeatedly.
- Camp downtime now approaches a usable side of chairs, sofas and beds instead of trying to stand on the occupied furniture tile. Chairs and sofas use the native seating action, beds use Build 42's native bed action, and thirsty residents prefer a nearby clean sink or well before withdrawing bottled water from camp storage.
- Fixed Kelly, and any other companion, freezing after successfully picking up a corpse for burial or burning. Build 42 represents corpse carrying as a grapple, but still expects the carrier to move from ordinary input. The bridge had begun treating every grapple as an exclusive animation owner, so it reported pathfinding and movement while refusing both path advancement and direct translation. A hostile grab still owns the body; the stock corpse-drag relationship no longer does.
- Added **Books & magazines** as a marked base-storage category. Residents classify literature before ammunition (an ordinary magazine could previously look like a gun magazine), sort books out of general storage, and proactively shelve carried literature even when their pack is light. This only happens when a real marked literature container is in range; without one they keep the item instead of dropping it. Private diaries, favourites, equipped items and work cargo remain protected.
- Idle camp residents can now read literature the camp actually owns. An empty-handed resident searches dedicated Books & magazines storage first, then other nearby marked storage that permits withdrawals, respects its per-item and general reserves, leaves personal and work cargo alone, borrows one exact unread book or magazine for the supervised reading action, and returns that same object to the same container on completion or interruption.
- Two calm residents at camp can now turn toward one another, approach conversational distance if needed, and have a short opening-and-reply exchange in their own voices. Party, speaker and pair cooldowns keep it occasional instead of turning the camp into a wall of speech.
- A companion who comes across a calm, visible, non-hostile new survivor now says hello. Both people stage a face-to-face meeting, the survivor answers after a natural pause, and the same pair does not repeat its introduction during the session.
- Smoothed the walk to scavenging targets. The earlier correction let companions keep moving while they turned, but they still snapped their steering toward the centre of every tile in the route. A scavenging approach now looks ahead along the same proven-open route that makes following smooth, without cutting through walls, closed doors, vehicles, hazardous edges or exact interaction-square arrival.

## 0.24.1 - Companions feel a hedge

- Fixed companions walking through hedges at full speed. Build 42 slows a character in foliage entirely through the animation: standing on a hedge swaps the walk to a slower push-through clip, and the game sizes each step from that clip's own movement. Companions take most of their steps from a fixed distance decided by the mod instead, so nothing between the decision and the body ever consulted the animation -- a companion crossed a hedge the player has to slow-walk through without losing a step.
- Companions are now slowed in foliage the way the player is. A tree square uses the game's own slow factor, including its Park Ranger and Lumberjack bonuses; a hedge, which has no tree to ask, uses the same value the game applies to a full-grown tree.
- Fixed companions not recognising hedges when choosing a route. A hedge declares itself through a property on the square, not through a cuttable object, so the existing vegetation penalty never saw one. Companions now detour around hedges as they already did around bushes and trees.

## 0.24.0 - Companions can aim

- Fixed companions never steadying their aim. The game lowers a character's aim delay while they hold a weapon on a target, and subtracts what is left of it from the chance of a critical hit. That step lives in the player's own update, which a companion deliberately does not run -- so every companion shot was fired as though snapped off the instant the gun came up. They hit, eventually, but almost never well: bullets flew, zombies took several rounds, and headshots essentially never happened.
- Companions now run the same aim-steadying step the player does. A companion who holds a target should now land the occasional clean kill rather than grinding a zombie down.
- New developer switches, both off by default and toggleable from the debug tab: one reports why a companion holding a firearm did not fire, including the engine's own weapon-readiness state, and one reports why a garment was or was not worn.

## 0.23.5 - Companions make a noise when they swing and shoot

- Fixed companions firing guns in silence. The game plays a weapon's swing or gunshot sound only for the player character, so a companion's shot made no noise at all -- while the bullet striking the zombie was still audible, because that sound belongs to the hit rather than to the shot. Companions now play their own weapon sounds, from where they are standing, once per swing.
- This was never only about guns: melee swings were silent for the same reason, and now are not.

## 0.23.4 - Close the hole in the reach check

- The reach check added last release let a companion through whenever it could not work out where the container was -- which is the one case it exists to catch, because a shelf it cannot locate is still a shelf across the room. It now falls back to the container itself, and then to where the container was when the companion set out for it, and says so in the log if it still cannot tell.
- Every refused reach is now logged with the actual distance, so a companion looting from across a room is answerable from the log instead of from a guess.

## 0.23.3 - Walk there, stand next to it, look at it

- Companions no longer walk to loot in visible single paces. Crossing a room to a shelf was being treated as a tactical reposition, so the strict turn-before-you-move rule applied to every step: step, turn, step. A follower covering the same ground was smooth for no reason other than a flag, and an approach walk now gets the same treatment.
- Companions no longer reach into a container from across the room, or with their back to it. Being beside the container was only ever checked while walking there; nothing re-checked it at the moment of the transfer, and which way they were facing was never checked at all. Both are now verified immediately before the animation. A companion that has drifted walks back rather than reaching, and one facing the wrong way turns around first.
- New developer switch reports why an owned garment was or was not put on, after a report of kneepads being carried around instead of worn. The cause is not yet known and nothing about clothing behaviour has been changed on a guess.

## 0.23.2 - Companions scavenge what they actually need

- Companions now pick things up in order of need instead of by a flat score. Previously a survivor with nothing to fight with could rate a TV dinner, or a trash bag, above a machete lying in the same room. The order is: a weapon first and emphatically so while unarmed, then a spare, then something to stop bleeding, then food and water as hunger and thirst demand, then clothing and armour, then everything else.
- Each step is judged on the companion's actual state, not a fixed weighting. A bleeding companion with no bandages treats finding one as an emergency; one already carrying bandages does not. A fed companion stops hoarding food. Ammunition matters to somebody holding a gun and to nobody else.
- An unarmed companion now walks toward the places weapons are actually kept, without being told to. The list of rooms and containers comes from the game's own loot tables rather than guesswork: gun and knife stores and their stockrooms, tool stores, hunting and army surplus, pawn shops, the bat, golf and knife factories and their shipping bays, camping and outdoor supply, sports and gym storage, and the ordinary domestic fallbacks - kitchens for knives, garages and sheds for tools.

## 0.23.1 - Companions finish the last step

- Fixed companions giving up on things they were walking to. A companion would stop a fraction of a tile short of where it was going, turn on the spot until the attempt timed out, and report that it could not reach a container it was standing next to. That is why scavenging failed while following looked fine: following has a generous arrival tolerance and a target that keeps moving, so the last fraction of a tile never mattered. Very close to a goal the direction to it is mostly rounding error, so the companion kept deciding to turn instead of taking the step. Steps shorter than a quarter tile are now taken directly.
- The combat phase tracer no longer cries wolf. It was counting requests to attack rather than attacks actually started, and a request is answered "already attacking" for a perfectly healthy swing -- so a normal fight read as 97 stutters per second when the truth was five swings in two seconds. It now reports both and judges on the real one.
- Keeping an attack alive no longer goes through the code that starts one. That separation existed underneath but the combat layer was still calling the starting path every pass and relying on it to decline.

## 0.23.0 - Combat audit complete, and companions with a character

This release gathers the 0.22.36-0.22.41 work into one version. Two themes.

**Companions are individuals.** They have ability scores -- Strength, Fitness,
Nimble and Sprinting, the game's own perks rather than a separate set of mod
numbers -- rolled once per companion and kept for good, plus traits drawn from
the game's own list. There is a character sheet under More -> Character. And
they can climb again: most of them were spawning with no physical ability at
all, which made fences literally impossible.

**Combat was audited end to end.** Companions yield their body to the game
during a hit or a knockdown, keep watching for attackers while pinned, sustain
an attack instead of restarting it every few frames, take one wound per bite
instead of two, report their own swings honestly, and stop at closed doors
rather than walking through them.

A disableable combat phase tracer ships with it, off by default, switchable
from the debug tab.

## 0.22.41 - Companions stop at closed doors

- Fixed companions walking straight through closed doors. The game's own pathfinder deliberately plans through them, because it expects whoever is walking to open the door on the way -- that is how the player works. A companion never opens doors that way, and nothing was stopping its body either, so it simply passed through. A companion now stops at a closed door instead of crossing it, and the existing door-opening behaviour takes over from there. Walls and open doorways are unaffected.

## 0.22.40 - Honest reporting for a companion's own swings

- Fixed a companion's swing failing silently. If the game's hit code errored partway, the mod saw nothing at all and eventually gave up with a timeout -- which invites trying again, on a swing that may already have connected. A failed swing is now reported as failed, says whether it might have partly landed, and is never repeated to get a tidier answer.
- Fixed a companion taking credit for someone else's work. A shove does no damage, so the mod judged it by whether the target ended up on the floor or had drifted a little -- which is equally true if you knocked the zombie down, or if it simply walked. A shove now counts only when the game's own collision ran against the zombie the companion actually shoved.
- When several hits land between two checks, that is now said plainly instead of being quietly counted as one. Gunfire is covered by the same reporting as melee.

## 0.22.39 - One wound per bite

- Fixed a single zombie bite wounding a companion twice. The mod decided a swing was over by watching whether the zombie still looked like it was attacking; a momentary loss of target -- which happens constantly for a companion the game does not track -- made it think a new swing had begun, and the same bite landed again. The game marks the start of every attack itself, and the mod now uses that instead of guessing.
- Fixed companions taking a wound from a bite the game had already decided did no damage. It turns out the game's own damage code does reach companions -- it finds its victim through the zombie, not through the player list -- so a bite that came up empty was genuinely blocked or defended. Adding an injury on top was inventing damage that never happened.
- Bites are now resolved from what the game actually reports: whether it processed the victim, whether it injured them, and whether the bite animation ran to the end. A bite the game handled is left alone; a bite it visibly never finished handling is the only one the mod completes itself, and one it cannot read either way is reported rather than assumed.

## 0.22.38 - Combat audit: reactions, pinned sensing, attack continuation

- Fixed companions playing a hit, stagger or knockdown animation without actually moving, keeping a stale walking step through it, and turning back toward whatever they were fighting mid-grab. The game owns a companion's body during those moments; the mod now yields position and facing to it, and only moves them itself when nothing native is in charge.
- Fixed a pinned companion going blind. While a companion is held it cannot make decisions, and the pass that finds attackers was switched off with them -- so newcomers were never noticed and, worse, a scan that simply had not looked yet could read as "nobody is holding you" and free a companion still being torn at. Companions now keep watching while pinned, and the mod can tell "nobody is there" apart from "nothing looked". Uncertainty can never hold a companion down indefinitely.
- Fixed the stutter when a zombie attacks a companion. The game clears a detached companion's visibility every single frame, and the mod restored it only a few times a second, so the attack kept being dropped and restarted -- the repeated lunge and bite-start poses. Keeping an attack alive is now separate from starting one, and the cheap half runs every frame for the handful of fights actually in progress.
- New developer tool: a combat phase tracer, off by default, switchable from the debug tab. When on it reports how often attacks are being restarted and flags the moment that rate means a stutter, so a playtest can show the problem rather than describe it.

## 0.22.37 - Ability scores and character sheets

- Companions now have ability scores: Strength, Fitness, Nimble and Sprinting. These are the game's own perks, not a separate set of mod numbers, so a strong companion really does carry more and hit harder, and a fit one really does keep going longer.
- Every companion is now an individual. Two Lumberjacks are no longer the same person: each one rolls their own scores around the baseline every player starts from, decided once when they are created and kept for good. Nobody can roll badly enough to be unable to climb a fence.
- Companions have traits. Some describe their build and follow their scores exactly the way the game assigns them to a player -- Weak, Feeble, Stout, Strong, Unfit, Out of Shape, Fit, Athletic. The rest are rolled per person from the game's own trait list: Dextrous or All Thumbs, Brave or Cowardly, Keen Hearing, Thick Skinned, Fast Healer, Smoker, and so on. Only traits the game actually acts on are used, so everything shown about a companion means something in play. A Fire Officer is never Cowardly.
- New character sheet, under More -> Character. It shows a companion's trade and aptitude, their four ability scores with the build they add up to, their traits, and every skill they have learned. It reads the companion as the game currently sees them rather than as they were written down.

## 0.22.36 - Companions can climb again

- Fixed companions being physically unable to climb a fence or wall. Most of them spawned with Strength 0 and Fitness 0, where every player starts at 5 and 5. The game scores a climb from those perks, and the mod applied its intended baseline of 5 only to backgrounds whose profession already trained that skill -- 24 of the 31 backgrounds name neither, so most companions never received it. In the last playtest the game's own log recorded 40 companion wall-climbs and 40 failures; the player, in the same session, succeeded. Companions now start with the same physical baseline as the player.
- The same two perks also set carry capacity, melee damage and stamina, so companions were quietly weak, permanently overloaded and out of breath as well. All of that improves with the fix.
- Fixed a reloaded save undoing the above. Restoring a companion replayed its saved Strength and Fitness verbatim, so a companion saved before this fix came back at 0 again. Restore no longer lowers those two below what the companion is created with, while any progress earned above it is restored exactly.
- Fixed companions walking the length of a fence retrying a climb they cannot make. The game decides a climb from the climber, not from the panel, so the panel next door was never going to work either. After three failed crossings a companion now gives up on that line and finds another way around.

## 0.22.35 - Combat and scavenging fixes

- Fixed companions refusing to arm themselves and fleeing every fight bare-handed. A pen is defined as a weapon by the game, so a diarist's two pens filled their whole weapon loadout: they reported themselves armed, stopped looking for weapons, and then could not fight, because a diarist's pen is deliberately never swung. Pens no longer count, and neither does a weapon broken beyond use, so a companion carrying only those will go and find a real one.
- Combat reports now say how many weapons a companion is carrying and how many of those can actually be used, so "fighting bare-handed" can be told apart from "carrying a broken axe".
- Fixed companions scavenging zombies' injuries. A zombie's visible wounds are implemented as hidden, weightless clothing worn in a `wound` slot, so a corpse offered them as loot and a companion would announce that they had found a wound. Companions now refuse any item the game marks as hidden or cosmetic, whatever kind of item it claims to be.
- Fixed scratches infecting companions with the Knox virus. `BodyPart.setScratched` takes `(scratched, forceNoInfection)`, and the mod passed `false`, which makes the game roll a 7% infection on every scratch. The mod's own rule is that only bites transmit, so scratched companions could sicken and turn for no visible reason. Confirmed against the game's own code, not guessed.
- Fixed the same problem in vitals restore, which is worse: every time a companion's saved body state was reapplied, each saved scratch **and** each saved cut rolled a fresh infection. Restoring a companion now reproduces exactly the infection level that was saved.
- Fixed lacerations being upgraded to deep wounds. A laceration now uses the game's cut operation, which is the injury actually rolled.
- Fixed a new scratch or laceration wiping out an existing infected wound on the same body part.
- Fixed a wound being reported as applied when only part of it landed. Previously only the health loss was checked, so a failing wound setter left a companion damaged with no wound, no bleeding and no bite. A partial wound is now reported as such, and the health loss is never applied twice.
- Fixed a zombie counting toward the wrong companion's pile-on. A zombie that switched to the player or another companion still counted toward the first companion's pin for over a second, so a crowd around one survivor could drag down a different one. A zombie that has picked a live alternate victim now stops counting immediately.
- Fixed a fatal drag-down reporting a completed kill when the kill was never carried out. The result of ending the companion's life was discarded; it is now checked, and death is confirmed before it is reported.
- A companion held in a real grab is now positioned by the game instead of standing still inside the animation. The engine adds a grapple offset to the held character's movement each frame, and the bridge was throwing that away, so the grab animation played while the body stayed where it was.
- The game's own paired-grapple system is now recognised. When a zombie really has hold of a companion, the mod stands aside: it no longer writes its own timed wounds on top, and no longer fights the get-up animation with repeated knockdown flags. A real grab and the mod's crowd pile-on are reported as what they are instead of being treated as the same thing.

## 0.22.33 - Review fixes

- Fixed automated corpse disposal being able to bury or burn a body whose diary sat inside a bag, or past the first 64 items. Companions now look through bags before any burial or burning, and check again just before the irreversible act. If that look cannot finish, the body waits instead of being treated as safe. Nested personal and quest items are protected the same way.
- Fixed base hauling stranding items. Workers now choose a store that actually has room, keep an exact record of what they carry, and on a refused deposit try another store or put the item back where it came from. A blocked or cancelled job no longer forgets cargo the worker is still holding, and no longer withdraws a second item on top of the first.
- Fixed every base job being blocked the moment a worker walked toward a storage or build site. The approach result was mistaken for a "this job is finished" signal.
- Fixed construction jobs reporting success when the build was cancelled or when an unrelated object appeared. A job completes only when the action actually finished and the requested object is standing at the target square; otherwise it stays open for another attempt.
- Fixed builders being blocked with "missing supply" while carrying the tool in a backpack. Bags are now counted, and a required item is moved into the worker's own hands before the build starts.
- Fixed bounded inventory searches restarting from the beginning every time, which could hide a diary or pen forever behind a big bag. Searches now resume where they stopped, remember an item they already found, and tell "not found yet" apart from "not there" so no second diary is ever created.

## 0.22.32 - Private diaries

- Added private diaries. When a companion joins, the game decides once whether they keep a diary (35% by default) and saves that choice. A diary keeper gets a book named after them (Living Fellows Private Diary) and a pencil if they carry nothing to write with. The pencil is never picked as a weapon. In a quiet, safe moment, and at most once per in-game day, they write a short entry using the game's reading pose. If the writing is interrupted, the page is not written. An entry started before midnight is not saved under the next day's date.
- Entries are only about things that really happened to that companion, and only what they could know: joining you, new scratches, cuts, deep wounds, burns, fractures, bullets, glass and bites on their own body, bandaging (credited to whoever actually did it: you, another companion, or themselves), escaping danger with you, and a friend's death they grieve.
- Wounds and the Knox virus are covered in depth: a bite the companion is hiding or has confessed, a plan to leave, fever that gets worse in three stages, the group's decision (watch, quarantine, exile, mercy), and learning that another survivor was bitten, told apart by how they found out and how they feel about it. Hidden infection never reaches the book; only the fever the companion can feel does.
- Diary text is chosen from over 330 hand-written passages in four voices: plain and guarded, warm, blunt, and wry and watchful. The same meaning is not repeated in a row. A later entry can quote an earlier page word for word when trust has really grown, or when a scratch they worried about has healed. A recently broken promise blocks the warm callback.
- Pages live in the book itself and stay readable wherever the book goes: on the author's body after death, in storage, or in your pack, even after the author's record is gone. Nothing is written after death. Right-click the book and choose Read to open a plain-text reader with dates, larger or smaller text, and paging. A living author's diary asks you to confirm first, and reading gives no reward.
- Each entry is stored as its own short text in the book's data. The game saves each text value with a 16-bit length, so one long value would come back empty after a reload. A book holds 60 entries and is never overwritten.
- Scheduled saves now restart their capture when a page is written mid-save, so the saved book and the saved diary state always match.
- New sandbox options: Companions keep private diaries, and Diary keeper chance.
- Diaries also cover everyday life, light and dark, again only from things that really happened. Light entries: first visits to notable places (a police station, Spiffo's, a strip club "for supplies"), studying a zombie by its outfit (a dead Santa, a jockey, a hazmat suit that didn't help), a fight worth telling with its real count, and the tall tale's number growing with every retelling next to the true one. Also: praise, encouragement, telling you about their past, a good mood that spread, workouts, reading, washing up, repairs, sawing planks and felling trees (added up per day), a week or a month together, and quiet days drawn from the weather, the season, hunger, tiredness, colds, a drink or two, being at camp, and their own habits and home town. Dark entries: watching someone get hurt, arguments and shoves, breakdowns (a smashed bottle, a shutdown), a broken promise, burying strangers, burning bodies, burying a fallen friend by name, a grief that lingers, and carrying out a mercy decision. Bodies carrying a diary are also skipped by automatic burial and burning.

- Fixed a bleeding companion stuck tearing clothing and starting to bandage over and over while its health drained. If something else needed its attention just as it finished tearing a rag, the rag was thrown away and the clothing put back, so it tore the same clothing again, with no pause. A finished rag is now kept, and the next attempt dresses the wound with it. An attempt that keeps failing now waits longer each time before trying again.
- Dirty rags and dirty bandages can now dress a bleeding wound, as in vanilla. Companions use them only when nothing clean is at hand, and you can use them when you bandage a companion yourself. Like vanilla, they stop the bleeding but go on already dirty, so the wound needs a clean dressing later; companions change it on their own once they have one. A dirty dressing is never used to replace another.
- A companion bandaging itself no longer keeps turning toward itself while it works.
- Companions now dress wounds that stopped bleeding before anyone covered them: scratches, cuts, deep wounds and burns. Before, only a bleeding wound was ever bandaged, so a neck cut that stopped bleeding stayed open and healed slowly, keeping the companion at low health. It is quiet-time wound care, the same chore that changes soiled dressings: done when it is safe, with a clean dressing or spare clothing torn into one, never a dirty rag. You can dress such a wound on a companion yourself too.

## 0.22.30 - Companions use marked base storage

- Inside the base, companions now use the storage you have marked and leave the rest to you. Any container marked as storage, of any category, is theirs to use: scavengers take what they need from it, and hungry or thirsty companions eat and drink from it, whether or not you have ever opened it. They never take an item below the storage's reserve. Memorial storage keeps its keepsakes and is never touched. Containers in the base that are not marked are left for you, opened or not. Before, companions scavenged the unmarked ones you had never opened and ate from the ones you had. Outside the base nothing changes.

## 0.22.29 - Open looting, action sounds, fear lines and a save fix

- Opened up looting. Scavenging companions now also search containers you have already opened, so a house you searched first is no longer closed to them. Inside your base, storage you have opened stays yours and is never scavenged. Hungry or thirsty companions still draw on your opened storage nearby as camp supplies, as before.
- More voice lines for the new moments. Infection crises gain more confessions, reactions for every stance, private confidences to a friend or to you, a friend keeping or refusing to keep the secret, and the bitten companion's replies; every crisis topic now has eight or more lines. Tall tales, paying respects and body language gain three or four new lines per topic.
- A bitten companion now voices its fear as the infection takes hold, in its own voice. First dread and denial ("I keep waiting to wake up."), then fever and cold ("I feel cold. Why am I so cold?"), and near the end the fear of losing itself ("I don't wanna lose myself."). It starts once someone knows about the bite or the symptoms show. A line comes every two to three minutes, sooner near the end, only in a quiet moment and never over someone else. It gives way to the existing last words when the companion turns.
- Fixed companions making no sound for many everyday actions, including washing at a sink. They use animation stand-ins so that vanilla effects never apply twice, and those stand-ins carried none of the vanilla action's sounds. Companions now make the player's own sounds when they wash themselves at a sink, wash clothes or rags, and read (the book or magazine opens, pages turn, it closes). The same goes for bandaging, tearing cloth, changing clothes, rummaging through and opening or closing containers while looting or sorting, and meals at faction camps. A sneeze or cough now has its voice too, and bandaging a companion yourself plays the bandaging sound. These sounds are only heard and draw no zombies. Eating, drinking and fetching water for needs, workouts, barricading, chopping, building and corpse work already used vanilla actions and sound as before. Repairs with tape or glue and crafting sheet rope stay silent, as they are in vanilla.
- Fixed saving stopping for every companion when one of them carried ripped sheets made by tearing clothing through vanilla crafting. Vanilla stores the sheets' filter life as a Java number that the companion save copy refused, so every save was abandoned and the previous one kept. Such numbers are now saved as ordinary numbers. Any other value a save cannot hold is left out of that one item instead of stopping the whole save.
- Fixed a badly wounded companion freezing in an aiming stance instead of following. Below critical health, any zombie in view made combat an emergency, and an emergency was never allowed to follow the leader or stand easy, even when the only zombies were far away and out of reach. A companion whose only emergency is its own health now keeps following, or goes back to its task, while combat keeps re-checking. A zombie that is close or attacking, a hostile human, or being surrounded still keeps it on guard.

## 0.22.28 - Flavor pack, base duty and crisis conversations

- Added the **Pyre** (burn site) zone and two production jobs. **Collect the dead** drags bodies from the camp and lumber areas to a chosen burial ground or pyre and buries or burns them there; the chosen area decides the method. **Burn the dead** burns bodies already lying on a pyre. Burial grounds and pyres may lie in the same reach band around the camp as lumber areas. Experimental until verified in play.
- Burning uses the stock `ISBurnCorpseAction` with a lighter and petrol from camp storage, and only on a marked pyre that passes a fire-safety check: outdoors, no buildings, structures, trees, stored goods or loose items nearby, and nobody standing close. Nothing is lit in rain unless the order allows it; if fire appears outside the pyre every worker stops and the order waits for a manual Retry. A body counts as burned once its fire is out.
- Bodies are moved with the stock corpse grapple (`ISGrabCorpseAction`, `ISDropCorpseAction`). Routes avoid windows, fences, stairs and slopes, and a worker drops the body at once when danger appears. If the grapple does not start for a companion, the job blocks with `drag_unavailable` instead of guessing.
- Fallen companions are recognized only by an exact, unique name match in the death history. They are never burned; Collect the dead lays them in an empty grave of their own that keeps their name, closes it at once with a named farewell and always queues a wooden cross. Player corpses and unidentified player-class bodies are never touched.
- New voice lines for dragging, lighting ("Burn, baby, burn!", "Disco inferno!"), watching the fire, fire spreading, rain and pyre farewells.
- Added a rare, low-priority downtime moment. After a long quiet spell, a companion may crouch over a nearby zombie corpse, using the stock low loot pose, and talk it through in its own voice. It comments on the outfit, the wounds and symptoms, how long the body has lain there, and who put it down. It also recalls Knox Knews, LBMW radio and the Exclusion Zone, and may close with civil-defense gallows humor or a word about Kentucky. Curiosity follows personality and profession: doctors, nurses, police and other hands-on trades lean in, cautious companions hang back, and a badly stressed one never looks. Faking or reanimating bodies are never approached. Each body is studied once, with per-companion and party cooldowns.
- Followers now hold formation when you stop instead of scattering at once. Idle downtime, opportunistic scavenging and voluntary idle moods (joy, restless or supply idles, ordinary rituals) wait until you have stood still for about 2.5 to 4 seconds. The delay is staggered per companion so the group does not break up in one beat, and it counts both movement input and actual position change. Moving again ends the wait at once, and an already running loot search still finishes.
- Followers no longer stop and start when zombies are visible but out of reach. When combat finds nothing it may engage (far, unreachable or not credible for the doctrine), a follower now keeps moving with you. Before, it froze into a guarded hold that released only once you were more than seven tiles away. Combat re-checks every 1.5 seconds, and anything close, immediate or human still wins at once.
- A follow route search that runs past its time limit, for example around a parked car, is now closed as an exhausted search and handed to the game's own pathfinder. Before, the same search restarted indefinitely and left the companion standing still.
- Fixed a companion wearing two bags, for example a duffel and a fanny pack, endlessly moving packed items back and forth between them. Every move succeeded and replayed the Loot pose, so the companion never followed. Packing now only takes loose items from the main inventory.
- Fixed a companion looping the Loot pose on the same bag, clothing or packing move. A move that fails, or is cancelled because the pose was knocked loose, now cools down for 30 seconds, doubling up to 10 minutes, instead of being proposed again at once. While following, these chores also wait until you have settled; being overloaded still takes priority.
- A Retreat order with nothing in view now regroups on you instead of freezing in place because there is no direction to run.
- Fixed scavenging companions retrying the same unreachable container every 15 seconds. A container a companion cannot reach now cools down for 15 seconds, doubling up to 10 minutes. The same backoff, starting at 30 seconds, applies to a container that keeps pulling it past the formation leash. Reaching the container resets the count; you starting to walk again only interrupts the trip and adds no penalty.
- A scavenging approach now counts as progress only when the companion gets at least half a tile closer, and gives up after 45 seconds. Before, a companion stuck behind an obstacle could keep "approaching" a container for up to ten minutes while its route status flickered.
- Fixed companions standing still far behind you. When you ran well ahead, a follower's route search could run out of time; instead of handing the route to the game's own pathfinder, it was thrown away as "stuck" and started again, so the companion stood still for minutes. A timed-out or starved search now goes to the game's pathfinder at once, and a leader more than 24 tiles away is followed with it from the start.
- Smoother following. A follower already walking now keeps moving through turns and only stops to turn on the spot for a near reversal. Before, it stopped for every bend sharper than about 37 degrees and for any turn already in progress. A companion walking the same way just ahead no longer makes the one behind stop, wait and sidestep; followers still yield to a companion that is standing still or coming the other way.
- Fixed companions attacking a zombie that was already dead. Build 42 recycles a dead zombie's object: it leaves the world and is reset to full health while the corpse lies where it fell. A companion still holding that object saw a live zombie standing on the corpse and kept swinging at the body. Perception and combat now drop any zombie that is no longer in the world, and a stuck attack on such a target is released like one on a dead target.
- Companions also no longer hit a corpse while it is being dragged. Build 42 briefly turns a dragged body back into a stand-in zombie lying on the floor; companions took it for a live zombie and counted it as a nearby threat.
- A bleeding companion no longer carries on with chores. Before, when it had no bandage and no clothing to tear into one, its medical plan failed and it went back to scavenging, washing or sorting its bags while it bled. Now it skips chores and voluntary idle activities until the wound is dressed, stays with you, and asks for a bandage at most every 45 seconds.
- Bandaging a companion yourself is more reliable. The companion now stands still from the moment you choose Bandage companion until your action ends; before, it could walk out of reach and the action silently stopped. If a companion is bleeding but you have no bandage or are too far away, the right-click menu shows Bandage companion greyed out with the reason instead of hiding it.
- The log now records medical events: bleeding (health and wounds), a companion asking for help, your bandage attempts and why they fail, a one-line summary of the wounds when a companion dies, and a companion opening a locked door with a key it carries.
- Fixed companions walking straight through closed and locked doors. When a route was handed to the game's own pathfinder, the companion followed it through any door in the way without opening it, because nothing checked the doorway and companions do not collide with doors on those routes. Now a closed door just ahead is opened the normal way, and a locked one stops the companion and marks that doorway as blocked.
- A bleeding companion now tears its clothing into a dressing by Build 42's rules. Cotton tears by hand into ripped sheets; denim and leather need scissors or a sharp knife and give denim or leather strips. Spare clothes in its bags go first, worn clothes only after that, and jackets, trousers, footwear, belts, holsters, helmets and armour are never torn. Before, only a few worn items named shirt, t-shirt, socks or scarf qualified, so a companion in full gear could bleed to death with nothing to tear. Denim and leather strips in an inventory now also count as dressings.
- Added party banter. It is speech only and never changes what a companion does.
  - A companion that is surrounded or held by a grab may yell a deadpan fake distraction at the zombies ("Is that a Spiffo's coupon on the ground?!"), and sometimes adds a verdict a few seconds later when it did not work. A companion near a grabbed ally may taunt the zombies instead. Pleas for help still come first, and a badly hurt companion does not joke.
  - When you stand still for three minutes, a nearby companion makes a joke; after ten minutes, another. Moving, working, sleeping, aiming or driving resets the clock, and a new round waits at least five minutes after the last joke.
  - The first time the party walks into a notable place (a police station, church, bar, school, hospital, morgue, gun store, Spiffo's, firehouse, gas station and about twenty more), one companion makes a remark. A former police officer, doctor, nurse, fire officer, veteran, mechanic, cook or fitness instructor has lines of their own for places like their old workplace. Each companion comments on each kind of place once, and remembers it across save and reload.
  - All flavor lines share a 20-second party gap, and a companion that spoke in the last 15 seconds waits.
- Added **tall tales**. A companion that fights well remembers it: four kills or more in one fight, or at least one kill after being pulled down or badly hurt. It keeps where it happened, how many fell, what it swung and who saw it. Later, in a calm moment at the base or when you have stood still for a minute, it tells the story. Every retelling grows. The count climbs, the second telling is suddenly pitch dark, the third gains an absurd guest and the fourth an old injury. "That thing at the gas station" becomes "the Battle of the Gas Station" and, in the end, "the Legend of the Gas Station". A companion who was there may state the real number. The teller never backs down, and if you were there it asks you to back it up. It is speech only and shares the banter gap. Each companion keeps up to six tales in its save; an untold tale fades after 60 in-game days, a legend never does. Bites are never told.
- Added **paying respects**, a rare downtime moment. After a quiet spell a companion may stop by a zombie corpse, crouch and give it a few quiet words. If the body carries a keepsake, such as a photo or a locket, the companion mentions it and leaves it there. Caring companions stop most and cautious ones least; a badly stressed companion never stops, and the chance doubles right after a fight. A calm friend nearby sometimes answers. A body gets one moment from the party, studied or mourned, and nothing on it is touched.
- Added **body language**. Companions now yawn, stretch, sneeze and cough, using the game's own short idle animations. The animations have no sound and change nothing.
  - Late in the evening, or when one of them is tired, a companion yawns. Others within a few tiles catch it a few seconds later, at most three in a row, and then the party goes ten minutes without another. The first to catch it may complain ("Stop that. Now I'm doing it.").
  - Getting up from a seat often earns a stretch, and so does the first idle moment of a morning at base.
  - Walking into a dusty storage unit or garage storeroom sometimes draws a sneeze, and standing around in the cold a sneeze or a cough.
  - A seated companion yawns or stretches without getting up. Each companion waits at least 90 seconds between gestures, and nothing plays in danger, while you are on the move, or while the companion is busy.
- Added **morning workouts**. Between 6 and 10 in the morning at base, a fitness instructor, veteran, police officer or fire officer does pushups or sit-ups for 20 to 40 seconds, once a day, and others nearby may join. A tired, winded or heavily loaded companion struggles through it. The ten-minute idle joke now starts a workout ("If we're waiting, I'm getting my reps in."). Workouts are visual only: they use the game's fitness animation without the vanilla exercise action, so there is no fitness experience, stiffness or endurance cost. They stop at once on danger or a new order, and the day of the last workout is saved with the companion.
- Fixed companions on stay, guard, base duty or a work order freezing for minutes with their weapon raised when a zombie they could not reach was in view, for example outside the base fence. Combat now steps back once it finds nothing it may engage, as it already did for followers, and base work, chores and idle life carry on. Combat re-checks every couple of seconds without cancelling what the companion is doing, and anything close, attacking, human or surrounding it still takes over at once. The log's `safety-hold` line now also names the companion's order.
- Fixed companions standing still in an infection crisis long after it was settled. Once the group had decided a bitten companion's fate, for example quarantine, everyone who knew about the bite kept "reacting" to it for good and never followed, worked or rested again. The bitten companion also froze from the moment of the bite until the group decided. Now bystanders react once and gather only while the group deliberates. The bitten companion lives normally until the decision and then follows it; "watch" means ordinary life under watch. A crisis whose subject has died or turned no longer holds anyone. Saves that are already affected recover on load.
- Infection crises now play out face to face. A companion who learns of a bite walks over to the bitten one, faces them and says their piece. They take turns a few seconds apart, and the bitten one answers the first to arrive. Nobody walks over in danger, and a follower waits until you stop walking; someone who cannot get there within 20 seconds says it from where they are. A bitten companion who trusts you walks over and tells you first, before the others hear it. One that would hide the bite may confide in the companion it trusts most instead. A protective or caring friend keeps the secret for now; a practical, fearful or authoritarian one pushes them to tell the group, and they do. If you are the one it trusts most, it tells you privately. Symptoms still give the bite away later.
- Companions no longer inch toward sinks and containers. Every ordinary step on open ground now turns on the move, as following already did; before, a companion walking to a container or a sink stopped and turned at every bend of an indoor route, taking one step at a time, and many trips ran out their 45-second limit.
- Fixed companions trying to wash at a sink over and over without moving. The trip aimed at the sink's own square, which a sink blocks, so it failed at once as an invalid destination and started again a second later. A wash trip now walks to a free square beside the sink, tub or well, and a source a companion cannot reach is skipped for a minute.
- Fixed survivors running through closed garage doors. The door check on engine routes looked only a few tiles ahead and opened a door once the survivor was within 1.6 tiles of it. An unrecruited survivor is updated about once a second, so at a jog it could pass the door between two checks. The look-ahead and the opening distance now grow with the distance covered since the last check. If an actor still passes a closed door, the log records `crossed_closed_door`.
- Scavengers no longer walk to the same locked door again and again. A locked door on the route to a container ended the trip only when the 45-second approach limit ran out, because the route treated it as a reason to plan again, and the next trip used the same door. Now the trip ends at the door. Every companion then skips loot in the room behind it for ten minutes, or until the door is opened, unlocked, or a companion has the key.
- Fixed periodic saves failing with seven companions. The background save gets a small slice of work every 50 ms and had 20 seconds to finish. With seven companions, busy frames kept delaying that slice, and the log showed "capture deadline exceeded" every few minutes. Delays no longer count against the deadline, and each companion adds three more seconds, still capped at two minutes. The game's own save was not affected, because it captures everything in one step.
- Fixed a Java IndexOutOfBoundsException stack trace in the log. It appeared when a companion picked up or dropped an item while its inventory was being checked for a save.
- Stay and Guard inside your base now start base duty. A companion told to stay in the camp area works the base's jobs, sorting, repairs and routines instead of standing on one square. Guard in the camp area makes it a guard that patrols around the square you picked; while on shift it keeps watch instead of taking general chores, and only a job meant for it by name pulls it away. Outside the base, Stay and Guard work as before.
- Companions on Stay, Guard or base duty no longer freeze aiming at a zombie they will not fight. A zombie far outside the fence made combat pick a target it could not engage, and the companion then held a stationary aim for minutes. Now it goes back to its own work, as a follower already went back to following. An attacker at close range, being surrounded, or a hostile human still keeps it on guard.
- Companions attack a zombie climbing through a window or over a fence as fast as they can, and one lying where it fell in. Such a zombie ranks first, is fought within 12 tiles under every combat style (Stealth only up close), and a companion runs to it instead of edging forward with its weapon raised.
- Being grabbed by zombies now works like it does for you. One or two zombies bite and scratch, but only three at once pull a companion down. While it is down it no longer plays the death drag-down animation over and over, is not forced back to the ground every frame, and is stopped once instead of every moment. That loop was the long jerky hug. It struggles once a second to get free, and once free it cannot be pulled down again for four seconds. Other companions within 15 tiles attack the zombies on it first.
- A zombie at arm's length that the last look missed is now checked again on the spot. Before, a zombie that had just come through a window could bite a companion that was still treating it as out of sight.
- Faction locations now name the nearest street, and the Java stack trace in the log is gone, for example after the debug tab's Locate faction house button. Build 42 does not let Lua read the map's street files, so every street lookup failed, fell back to coordinates, and logged an error. The native bridge now reads the street data, so faction summaries and contract locations give the nearest street within 300 tiles. Lua calls on game objects that Lua cannot access are now refused quietly instead of logging a stack trace.
- Debug bandit camps, and a second debug household, can now find a house. The debug search only looks within 55 tiles of you. It used the 300-tile spacing that keeps naturally spawned factions apart, so once one faction lived nearby it rejected every house, and the debug tab only said no_valid_loaded_house. A debug spawn now only has to stay 16 tiles from an existing faction's house. A failed search also names the reason it rejected most houses, for example house_too_close_to_faction.
- The base layout overlay now highlights zones and storage in colour. Each zone gets a see-through floor tint in its own colour plus an outline; the camp area gets only a faint tint, since it covers the rest. Each registered container gets a tile in its category colour under it, as well as its outline. A legend at the side of the screen lists the zones and storage kinds on screen. You can toggle the overlay with End (rebindable under Options, Key bindings, Living Fellows), from right-click, Living Fellows, Base life, or with the Base tab button as before. Zone outlines no longer pass a fractional line thickness to Build 42, whose line drawing takes whole numbers.

## 0.22.27 - Reliable climbing, saves and follow recovery

- Let native high-fence traversal own its approach and landing transition instead of running room-entry or blind-corner poses against the unseen square beyond the fence.
- Reject dead and zero-health combat targets again at the final action boundary for melee, shove, stomp and firearms, preventing a stale shared snapshot from starting another corpse attack.
- Reduced the forced dead-target native swing tail from 1.8 seconds to 0.6 seconds; normal animation exit still wins earlier, while retained Build 42 attack/shove latches no longer look like several seconds of corpse attacks.
- Reworded supervised logistics status as natural activities such as "repacking my gear" instead of treating a localized item name as a place (for example, "logistics pack near Bukser").
- Skip stale tail indices when the fallback zombie roster shrinks during a resumable scan, avoiding caught Java bounds exceptions and the perception stalls they caused.
- Fixed companions freezing at low fences. The inherited `hopFence` entry only fired the player's contextual Lua action, which failed for a companion with `attempted index: StopAllActionQueue of non-table: null` and never climbed. Companions now validate the edge and use the same native `climbOverFence` call as the stock climb action, player-built hoppable fences use `climbThroughWindow` directly, and the bridge refuses every contextual player action on a companion's behalf.
- Climbs are submitted only while the stock animation graph can accept them. A companion that is still strafing, aiming or turning keeps its traversal and climbs a moment later instead of timing out at the fence and replanning.
- Scheduled saves no longer abort repeatedly in longer sessions with several companions. The capture deadline rose from 5 to 20 seconds of live work, paused or stalled time no longer counts toward it, and a companion whose inventory changes just before commit is recaptured on its own instead of discarding the whole save.
- Inventory capture re-reads list sizes between resumable slices, so an item dropped mid-save is ordinary churn instead of a caught Java `IndexOutOfBoundsException` in the log.
- Companions no longer stand guard forever against a zombie they cannot reach, such as one behind a tall fence. When combat has no usable action, nothing is attacking, and the leader has moved farther than follow distance plus four tiles, the stationary hold now ends after four seconds and the companion rejoins the leader while still re-checking combat every tick. Immediate attackers, encirclement, hostile humans and critical-health retreats keep the hold. Each hold is logged (throttled) with its reason, threat distance and leader distance.

## 0.22.26 - Reliable base production

- Added base production: finite, player-visible orders to fell trees, saw logs into planks, dig graves and bury the dead. Orders use the ordinary base job queue, one or two residents, camp storage for tools and materials, pause/resume/retry/cancel and readable blockers. New **Lumber area** and **Burial ground** zones mark where the work happens.
- Lumber areas may lie up to 30 tiles outside the camp boundary. Only lumber work (felling and hauling its logs) may path across that band; every other job still walks home first, a worker beyond the band returns to camp, and outside the camp no new tree is started between 21:00 and 06:00. Outside the camp the Living Fellows base menu offers only the lumber area.
- Felling runs the real `ISChopTreeAction` with an axe fetched from storage. The tree counts only once it is gone from its square; the logs it drops stay ordinary world items and one linked gathering order hauls them to storage. Loud work never starts with a visible threat nearby, winded workers rest for a bounded time, and a stuck chop is cancelled after three minutes. If a companion's chop animation events never arrive, a watchdog uses vanilla's own server-side event emulation until a native hit is seen.
- Sawing withdraws one log at a time through the verified storage transfer, runs the vanilla `SawLogs` handcraft with the exact log and saw pinned as inputs, proves the three new planks, and deposits them into the chosen storage.
- Burial digs vanilla graves on natural ground (digging one on demand), buries bodies already lying within two tiles of an open grave with the real `ISBuryCorpse`, fills the grave when it is full or the order is done, and can queue a wooden cross built from camp planks. Bodies still carrying items and fake-dead zombies are left alone unless the order explicitly buries belongings.
- Each closed grave gets one short line: a prayer or a line of bleak gallows humor chosen by personality and mood, a salute, and sometimes an "Amen" from a nearby resident. Ritual quirks bring their own burial liturgy. Work lines stay occasional, respect actor and party cooldowns and fall silent when danger is visible.
- Production orders persist in their own versioned base document. Unknown operations are quarantined and re-emitted unchanged, and an order bound to a missing zone or storage fails the restore closed.
- Reconciled completed saw actions before pause/cancel teardown and persisted a bounded pre-action plank-count receipt, so finished output is adopted once after interruption or reload instead of consuming another log.
- Extended the scheduled-save work revision across production lifecycle, progress, grave, counter and cargo-marker mutations, and added production cargo identity to the final actor-inventory proof.
- Added exclusive body and grave claims plus an exactly-once burial outcome guard, preventing two assigned residents from crediting the same corpse or competing for the last grave slot.
- Made burial search advance across remembered and discovered graves until it finds a viable grave/body pair, and constrained automatic grave sites to locations with an eligible body nearby.
- Preserved linked log-hauling demand beyond the 100-item child cap by splitting overflow into additional gathering orders and retaining any temporarily unqueueable remainder on the production order.

## 0.22.25 - Coherent work and bounded perception

- Bound scheduled actor-inventory capture to a monotonic gathering-ledger revision and included work-cargo markers in the final inventory proof, preventing cross-slice saves from publishing orphaned cargo or stale receipt accounting.
- Retired only the departing worker's gather jobs on duty-off, cancelled its owned movement, and added claim-time cleanup for restored stale assignments without disturbing the remaining workers or receipt history.
- Kept gather orders runnable while matching candidates are on finite cooldown or temporarily owned by another worker; expired candidates resume automatically and permanently exhausted candidates are reported separately from a genuinely empty area.
- Made protocol-8 spatial candidate admission resumable by observer, charging every inspected entry to the existing query/deadline budget while retaining fair eventual coverage and incomplete negative evidence across yields.

## 0.22.24 - Fair work and perception

- Made gathering distinguish accepted navigation from verified physical arrival. Workers retain multi-update movement, require a real same-square interaction position with direct contact, and only then settle, animate and transfer the exact item.
- Made protocol-8 spatial perception fair beyond its 64-entry queue. Same-identity producer refreshes no longer re-admit the head before the tail, 65/128/1000 local-candidate scans finish within a bounded number of observer pulses, and the coherent spatial index no longer receives a redundant linear roster pass.
- Separated native vehicle/seat ownership from moving coordinates in scheduled-save validation. Continuous driving can now commit while seat, vehicle, registry and inventory changes still invalidate staging; the published vehicle and actor placement are refreshed at the final barrier.
- Added a public marker-cleanup retry for completed and cancelled gathering orders without reopening work or changing delivery accounting. Pending/exhausted cleanup is visible in the Base UI and keeps its receipt/storage binding until verified removal.
- Unified successful work-route finalization across direct and multi-goal arrival, allowing ordinary `requestAny()` work trips to teach the bounded shared route cache before interaction handoff.
- Made live rejection of a changed cached edge release its step/choke reservations and acquire a posture-safe stop before replanning. A rejected stop now propagates as failure instead of reporting successful waiting while stale movement continues.

## 0.22.23 - Atomic state and work recovery

- Separated immutable work-receipt ownership from current gather assignments, so duty-off can leave a valid zero-worker paused order and terminal or unresolved cargo history survives repeated save/restore without weakening active ownership validation.
- Preserved proven floor-item absence through tri-state pickup recovery and prefer the exact managed native item over snapshot reconstruction after mutation-then-failure, preventing both lost recovery and duplicate cargo.
- Preserved Medical/Downtime delegate result reasons, made completed bandages finish exactly once, and let expired stable-idle chores enter their ordinary blocked retry state.
- Enforced storage withdrawal settings and per-item reserves both during haul/sort selection and at the authoritative post-animation transfer, so concurrent workers cannot collectively consume reserved stock.
- Released successful delivery references immediately and added a durable, bounded marker-cleanup phase for the rare terminal delivery whose ModData marker cannot yet be cleared. Pending cleanup pins its receipt and destination until an explicit or scheduled retry resolves it.
- Normalized every numeric native bulk-table write to Kahlua's Lua-number representation and reject malformed item/zombie bulk results before they can bypass the proven Lua fallback.
- Decoupled coherent zombie-snapshot publication cadence from negative-evidence identity. Stable 129-1000 zombie rosters can now finish bounded observer scans while a current spatial validation catches zombies that move into range; identity churn still invalidates absence immediately.
- Added a final atomic scheduled-save barrier over registry lifecycle, every active actor's complete inventory/equipment ownership sequence, actor/virtual vehicle state and trade-recovery state. Cross-actor transfers can no longer publish a duplicated or omitted item merely because each local capture was internally stable.
- Routed quarantined `tradeRecovery` through the same canonical subsystem definition used by save and restore, so its explicit retry action is available and preserves the raw document until accepted.

## 0.22.22 - Responsive work routes

- Started fixed gathering, storage, building and needs movement through a validated straight-route fast path before allocating A*. Successful obstructed companion work trips now populate a bounded, coordinate-only session cache with nearby suffix joining, first-edge/live per-step revalidation and ordinary resumable A* fallback. Combat, survival, moving targets and stealth routing bypass this cache.
- Added navigation counters for stationary fast-path hits, work-route lookup/record/repair/invalidation, A* starts/nodes/yields/completion and request-to-first-motion latency. The movement recorder now reports route strategy, expanded nodes, planning/first-motion time and shared work-cache use.

## 0.22.21 - Maximum response and performance

- Added protocol-8 main-thread bulk reads for scalar item capture, topology facts and coherent zombie snapshots, with strict Lua fallback and no game/Kahlua objects on worker threads.
- Replaced allocation-heavy protected Java calls with 0-3 argument fast paths plus successful Java-metatable method caches, reset on runtime/bootstrap generation changes. Decision rounds now share a synchronous spatial read batch.
- Made scheduled world saves resumable and atomic: 0.75 ms background slices, before/after inventory/equipment identity verification, two churn retries, a five-second deadline and preservation of the prior complete document. `OnSave` remains fresh and synchronous.
- Made roster refresh resumable and atomic on a fixed 50 ms background pulse, preserved live Status/Orders/Loadout controls across value changes, cached render text/color work and kept Debug/Factions refresh explicit. Save/UI slices keep their bounded cadence under load while remaining behind combat/survival. Optional fine-grained native/decision/item/topology/UI profiling remains off by default.
- Made tree trunk squares non-passable and kept clearance penalties on their neighbours, so Lua routing agrees with the native player pathfinder instead of repeatedly driving companions into a tree.
- Preserved vanilla fence/window root motion for companions and accepted a verified boundary crossing even when the animation lands beyond the nominal destination square. Terminal traversal records now outlive the exit-clearance window, and climb speech follows the observed result rather than only the initial roll.
- Separated ordinary catch-up speed from survival-urgent navigation. Followers still keep running briefly after the player slows, but retain room, hazard and traffic policy; an unreachable Stealth catch-up now returns to sneaking after a bounded commitment.
- Validated continuous follow steering along the actor's actual swept line, bounded open-door fallback attempts, and preserved the final portal edge when erasing a loop from the player's breadcrumb trail.
- Allowed scavengers to use proven-open diagonal corner contact while requiring the actor to occupy an actual interaction square, preventing both skipped corner counters and through-wall looting.
- Strengthened work and trade recovery: exact container identity is independent of the 256-item routine scan, proven destination deliveries can leave quarantine, dormant restored trade owners get a fresh recovery window, and terminal trade quarantines have bounded retention.
- Kept multi-worker gathering active when one resident leaves duty, made candidate cooldown identities unique under FIFO trimming, and prevented dormant registry records from masquerading as live actors.
- Documented the bridge's synchronous wall-climb outcome context and made its guard volatile.

## 0.22.20 - Responsive traversal and living encounters

- Added a short-range player-track follow path with continuous lookahead, safe open-ground interception and loop erasure. Companions respond sooner, stop tracing the player's circles, keep moving through ordinary bends and retain sticky catch-up running after the player slows or stops.
- Rebuilt portal planning around the player's real affordances. Low fences use validated `hopFence`, tall football fences use the native wall capability/action, player-built hoppable thumpables use the contextual E-style climb, and doors, garage openings, windows, frames, stairs and slopes retain ordered choke ownership.
- Centred window and fence approaches on the correct source side and kept traversal owned through native completion and far-side clearance. Failed climbs now fail and recover like player attempts instead of relocating the actor or accepting feet left inside the obstacle.
- Preserved reachable pre-portal breadcrumbs when a direct follow chord is blocked, added bounded multi-fence planning and classification coverage for related world objects, and shortened moving Follow searches so a stale route cannot leave the companion stationary for the generic planning bound.
- Anchored companion first-name labels from their bottom edge above the head at every zoom level, stopped UI refreshes from collapsing the follow-distance selector, and restored the shared menu cue for Home and the collapsed mini button.
- Added occasional personality-, morale- and stress-aware spoken reactions for successful, difficult and failed tall-wall climbs, with actor and party cooldowns to prevent a fence-line chorus.
- Gave new unaffiliated survivors an identity-stable 50% chance of one weak household melee weapon. All recruitable neutrals now scavenge before recruitment; unarmed survivors search more often around their own position and prefer real weapons in kitchens, garages, sheds, workshops and storage/tool containers while combat and immediate danger remain authoritative.
- Expanded Kahlua, navigation, gameplay, UI and installed native-bridge regressions for continuous following, traversal entry/exit, world-object classification, action ownership, name anchoring, menu audio, climb dialogue and neutral starter/scavenging behavior.

## 0.22.19 - Dependable gathering and recovery

- Added finite physical gathering orders for logs and planks. The Base view binds one camp work zone, one exact registered destination and up to two residents; workers scan loaded squares incrementally, walk to an existing floor item, use an effect-free loot pose, carry that exact native object and count only its verified deposit.
- Added durable work-cargo receipts across selection, carrying, delivery, pause, cancellation, actor retirement and save/reload. Quota reservations prevent two workers from over-delivering, unloaded evidence waits without inventing a result, ambiguous ownership quarantines without copying, and explicit retry, destination change and cargo release remain player-controlled.
- Made detached item reconstruction journal the factory-created native object before `ItemContainer.AddItem` can mutate or throw. Root/build markers are attached before optional native-ID reads, and cleanup retains an exact reachable anchor whenever any created child or weapon part cannot be proven removed.
- Kept persisted partial reconstruction evidence fail-closed when its native object cannot be found in either original inventory. A partial moved to world space, a corpse or a third container—or restored with a changed native ID—can no longer be treated as absent and silently duplicated.
- Made trade recovery compensate every verified half-transfer back to its original source before closing the journal. Destination ownership is no longer accepted as successful rollback, including when the trade finalizer fails after both items moved.
- Invalidated held negative zombie evidence when two complete same-count native passes disagree or a sliced pass is incoherent. A changing roster can no longer keep an obsolete room-clear or trade-safety proof merely because its total count stayed constant.
- Extended the coupled Kahlua and installed-JAR gates with mutation-then-throw/nil insertion, failed native-ID capture, partial artifacts outside both owners, changed IDs, one- and two-sided half trades, finalizer rollback, same-count roster churn and the exact `InventoryItemFactory.CreateItem(String)` contract.

## 0.22.18 - Verified trade recovery

- Made detached trade reconstruction transactional across native failures. Every generated root records its native item ID before state mutation, generated roots and weapon parts carry a build identity, and only a recaptured snapshot match can advance the root from `building` to `verified`. Failed cleanup retains the exact partial identity across save/restart and never creates a replacement until removal is proven.
- Required both inventory membership and the native `getContainer()` pointer before a marked item can finish recovery. Absence from the two original inventories permits reconstruction only when the live transaction persisted an explicit detached proof; ambiguous absence, including an item on a corpse, in world space, or in a third container, is quarantined without spawning a copy.
- Added an explicit `retired` owner transition before dead companions leave the registry. Unresolved death ownership becomes a durable, quiet quarantine that neither resurrects the actor nor blocks unrelated households, while marked native items remain excluded from later barter.
- Added a persisted rotating recovery cursor, bounded backoff, attempt/age limits, and faction-scoped blocking. Healthy tail records now receive work behind permanently unavailable owners without allowing unlimited per-tick recovery.
- Passed the live destination actor to `ItemContainer.hasRoomFor` during both preflight and insertion. Capacity regressions now reject a missing or incorrect actor in both barter directions.
- Corrected mutable item persistence for partially eaten food, raw food mood/thirst values, and ordinary versus drainable item uses. Stable negative perception evidence now remains valid until the zombie population changes or a replacement roster publishes.
- Added coupled Kahlua integration coverage for failures before and after the recovery marker, rejected/no-op removal, weapon-part restoration, owner-pointer conflicts, native-ID restart recovery, third-container ambiguity, dead-owner quarantine, and 33-record queue fairness.

## 0.22.17 - Durable recovery and lifecycle safety

- Made failed barter recovery durable per item. Unresolved transfers now carry a stable identity, intended source and destination, transaction phase, and a complete mutable item snapshot in world-scoped persistence, allowing a save/restart to restore exactly one verified owner without duplicating already-resolved items.
- Added a bounded high-priority recovery pulse and blocked companion removal or household hibernation while that actor still participates in unresolved trade ownership. Hibernation reconciles before capture so its snapshot cannot omit a newly recovered item.
- Made native bridge readiness publication atomic with bootstrap-generation ownership. An exposure callback retired while in flight can no longer publish readiness or waiting state over its replacement.
- Built fireteams from the complete active registry before filtering recruited followers, preventing unrelated household or bandit actors from consuming the configured companion prefix.
- Kept relationship-cache timestamps tied to real relationship scans instead of cache reads, so frequent perception requests cannot postpone ally and protected-actor refresh forever.
- Added restart, mutable-item, per-transfer, lifecycle-pinning, registry-prefix, relationship-cache, detached-item persistence, and stale-bootstrap publication regressions. Rebuilt the reproducible Java 17 bridge payload.

## 0.22.16 - Transactional safety and stable perception

- Preserved native key identities, partial-use values, customized food nutrition and cooking state, and explicit false item fields across companion and household reconstruction. The installed Build 42 API gate now verifies every persisted native setter.
- Rebuilt barter as an exception-safe ownership transaction. Every item is journaled before mutation, transfer authorization always closes, failed removes/adds/finalizers restore verified owners and faction state, and unresolved native failures retain exact item references in managed recovery.
- Evaluated trade capacity after both sides' outgoing items are detached, allowing valid reciprocal exchanges at full capacity while keeping unknown capacity checks fail-closed.
- Required fresh, complete native discovery and line-of-sight validation before trade or destructive faction hibernation can conclude that an area is safe.
- Made an empty native zombie roster immediately authoritative and non-empty absence require two matching identity passes. Count changes, duplicate/missing entries, and observer-cursor replacement now invalidate negative evidence without delaying positive threat discovery.
- Let stable CQB membership converge after equipment, weapon-priority, or doctrine changes, with the existing debounce preventing momentary inventory changes from reshuffling the fireteam.
- Isolated native bootstrap workers, queued callbacks, and exposure tickets by generation so a failed or retired run cannot mutate or suppress its replacement.
- Added fault-injection, mutable-roster, persistence, formation, native-signature, and bootstrap-lifecycle regressions for the repaired paths.

## 0.22.15 - Quieter threat signals and companion nameplates

- Changed visible-zombie warnings from repeating on an elapsed timer to one report per uninterrupted threat episode. A higher danger band still warns immediately, while a seven-second clear window and 30-second actor cooldown prevent brief line-of-sight flicker from restarting the same discovery.
- Raised the party-wide warning gap to ten seconds so multiple companions do not take turns signaling the same pack.
- Added subtle first-name labels above recruited companions within 20 tiles. Labels respect the local player's square visibility, fade with distance, never reveal actors through walls, skip occupied vehicles, and yield the head-text lane while the companion speaks.
- Added the default-on `Show companion first names` sandbox option and UI/config regressions for visibility, speech overlap, disabling, continuous threats, and escalation.

## 0.22.14 - Runtime safety and exact relic recovery

- Closed an action-supervisor re-entrancy hole that could let a lower-priority order overwrite an urgent survival action, and added explicit per-actor retirement cleanup for Kahlua tables that cannot actually be weak.
- Moved shared companions, households, factions, bases, and community state into world-scoped ModData, while keeping player-relative state on the character. This intentionally starts a new schema while save compatibility is not yet required.
- Kept bounded native zombie discovery progressing when the world zombie count changes, exposed Kahlua globals only on the game thread, and made hostile native actors respect square visibility instead of rendering through walls.
- Added ally-in-arc protection for melee and stricter firearm lanes, made trade capacity checks fail closed, and valued damaged, rotten, burnt, or depleted goods by their actual state.
- Preserved exact floor-item ownership as a tri-state transaction. Failed pickup and rollback paths now retain one verified owner or a managed recovery record instead of losing or duplicating the item.
- Made rubber-duck relic recovery resumable across crowded squares, object reordering, interruptions, and unloaded chunks. A duck is declared lost only after two complete matching scans prove it absent.
- Pinned the native bridge to reproducible Java 17 bytecode, rebuilt the shipped JAR, and expanded CI and Lua regressions for the repaired runtime paths.

## 0.22.13 - Positional voices and consistent menu audio

- Restored Build 42's character-owned sound-emitter update for native companions. Vanilla scratch, laceration, bite, and being-eaten vocals now start from and continue to follow the injured companion's world position without adding a duplicate Lua scream or artificial zombie-attraction event.
- Normalized every companion descriptor to the matching `VoiceMale` or `VoiceFemale` prefix during native construction, ordinary spawning, restoration, and the guarded experimental fallback. Added installed-runtime API and actor controls for the hidden emitter lifecycle and sex-correct voice identity.
- Made docking the Living Fellows window play the same menu-open cue used by the mini button and Home-key toggle, while undocking and closing continue to use the shared menu-close cue. Added UI regressions covering all four entry and exit paths.

## 0.22.12 - Verified interaction and perception

- Bound direct barricade, unbarricade, and dismantle orders to a persistent object identity instead of a mutable square index. Save/load and object reindexing retain the intended target, while removal or replacement fails closed without acting on a neighboring object.
- Gave each observer independent ownership of an adopted native perception roster. Faster companions can publish later cycles without starving a slower observer before it has completed the current bounded scan.
- Made room-clear reports require fresh, complete native discovery and deferred line-of-sight validation from the companion's current square. Partial, stale, displaced, or visually unfinished coverage now reports uncertainty instead of a false clear.
- Made one-shot door orders restore the companion's prior Follow, Stay, Guard, or base-duty state after success, rejection, target loss, obstruction, or timeout. Also repaired the navigation boundary that called inaccessible door helpers.
- Rebuilt floor-item pickup as a verified ownership transaction. The exact world representation must disappear before the inventory receives the item; failed removal or destination insertion rolls back to one recoverable owner, and repeated requests remain idempotent.
- Added deterministic regressions for work-target replacement and persistence, fast/slow shared scans, incomplete room coverage, door terminal states, and world-item removal/add/rollback faults.

## 0.22.11 - Kentucky rituals and companion expression

- Added persistent, personality-led companion rituals: saluting Spiffo, blessing bourbon, apologizing to mannequins, reporting to garden-gnome command, and delivering increasingly unhinged Kentucky sports pep talks. One discovered ritual becomes that survivor's signature habit, grows from a quirk into a routine and tradition, reacts to stress and temperament, persists across saves, and appears in the relationship journal.
- Added the Rubber Duck conversion. A companion who loots the exact `Base.Rubberducky` permanently adopts it as a protected personal relic, carries it home, places that same inventory object on a safe camp floor, faces it, performs a staged worship animation and personality-specific dialogue, then retrieves the exact object. Combat, movement, and other interruptions leave a persisted recovery marker so the companion returns for the same duck later without duplicating or deleting it; the rubber-duck key ring is deliberately not accepted.
- Added rare lone-walker recognition barks in a Fallout-flavored Kentucky style. A companion may mistake one zombie for a former coach, deputy, shift manager, neighbor, or a deceased teammate; profession, personality, morale, stress, grief, and stored male/female identity select the line and its pronouns. The sight creates a short-lived thought, and some companions safely admit the mistake after the threat is dead.
- Added sparse, post-transfer scavenging reactions: companions now name the item they actually received, celebrate strong finds, complain about poor-condition junk, and recoil from filthy or corpse-sourced loot. Personality, morale, and stress shape both whether they react and how the line reads; matching thumbs-up, clap, shrug, or thumbs-down gestures are attempted only after the verified transfer completes.
- Removed every body-tapping direction from visible-zombie signal text. Quiet alerts now use only fingers, pointing, fists, and readable hand signals that match the played warning pose.
- Fixed a dead-target native attack lock that could leave a companion striking a corpse and unable to follow. After the bounded finishing-swing tail, the bridge now clears and verifies every independent attack, shove, stomp, animation, aim, floor-target, and SwipeState owner before movement can resume.
- Fixed companions entering repeated `IdleState`/unknown-blocker recovery while incremental Lua routing was still running. Route planning now owns its deliberate stationary phase, preserves a bounded forward-moving Follow search, gives native `pending` pathfinding its full 6.5-second startup window, and starts a fresh movement-progress window once the native route becomes ready. Genuine active paths with no position progress still use the short stall timeout.
- Fixed a reproduced open-door stall and tile-centre snapping: the native companion now consumes the animation movement accumulator once per frame, matching the player lifecycle. Invalid native movement is rejected before physics, including a reproduced zero-speed/zero-distance pathfinding edge case. The original failing doorway passed a physical round trip with finite coordinates and intact square membership throughout.
- Corrected combat ownership and cadence: holding range or starting a swing releases old approach input, and follow-up attacks respect the player's native melee/recoil recovery. Weapon-specific defensive spacing anticipates closing threats, while approach steps stop at useful reach instead of continuing into body contact.
- The decision loop preserves a finishing swing after its last target dies; ordinary Follow/Stay cannot clear the animation tail. Impact events are consumed independently of decision selection, while actionable critical medical needs and native hit/grab reactions retain precedence.
- Added endpoint and expiry limits to manual door/fence alignment and combat approach. Native path requests distinguish searching, route readiness, movement and stopping; cancelling or replacing a route discards its old continuation.
- Repaired moving formation routes without letting their retained path grow forever: consumed prefixes are compacted, a reused goal trims the existing tail, and repaired routes have a hard 256-node ceiling. Search slices now obey both a node quota and a real two-millisecond deadline while preserving an unfinished edge for the next pulse.
- Removed completion spikes from route selection. Threat, ally, vegetation, signature, and route-danger evidence is collected incrementally and reused; topology facts are shared only inside one synchronous slice, then re-read after yielding. Indoor retreat consumes a freshly validated local escape before considering a wider search.
- Replaced calm, repeated escape flood fills with a demand-driven continuation. Dense portal maps no longer report a partial sixteen-portal prefix as complete, and final escape candidates receive a fresh edge check before movement begins.
- Expanded practical visual acquisition to 24 tiles. Companions share one bounded native zombie-list pass per pulse, then independently enforce current range, same-floor, and native wall/door LOS. Hidden zombies remain hearing-only contacts and cannot become combat targets from sound.
- Reset stale no-effect collision history whenever any confirmed hit lands, including after a target change, so old misses cannot distort spacing or authorize a later attack result.
- Native fence, wall, window and rope requests retain ownership while their animation event is starting. Delayed entry is no longer an immediate failure, and bounded recovery clears queued traversal events without relocating or recreating the companion.
- Observe actual player climb states, not the legacy `isClimbing()` flag that stays false during normal fence/wall/window animations. Window effects keep ownership until their animation tail finishes. Bridge protocol 7 requires the matching native JAR on restart.
- Made Build 42's native attack collision the sole damage owner for companion melee, shove, floor-weapon, and stomp attacks. The bridge now reports the exact target and hit count for each collision and sets the real non-local stomp stance immediately before collision; a miss remains a miss, with no synthetic `Hit` or health fallback. The target-specific contract advances the bridge to protocol 7.
- Grounded finishers commit one stable preference per zombie instead of rerolling every AI tick. A healthy held melee weapon, including a hammer, normally uses its native floor clip; protected feet, weapon wear, fatigue, panic, and personality allow bounded variation. A companion never walks deeper into bite range merely to stomp when the held weapon can already reach, and both choices retain native cadence, hit zones, footwear power, and damage.
- Medical rescue selection excludes dead patients, including zero body health before the death flag updates, and cancels active treatment if a patient dies. Unbandaged healthy body parts no longer appear to have dirty bandages. Low health without a treatable wound no longer selects impossible self/rescue medicine or strands Follow behind a safety hold; critical health still prioritizes real danger. Explicit legacy downed recovery clears its state only after the native recovery action is accepted.
- Removed noncolliding debris from movement blockers, checked actual body clearance through doorways, and separated attempted portals from proven static obstructions. Build 42's misnamed vehicle-collision flag also covers walls and doors; a vehicle blocker now requires a real vehicle. Failure logs retain native state and path evidence from before cancellation.
- Visible-zombie warning gestures now stop any old route, turn toward the exact observed zombie, and hold that facing briefly while the emote reads. Immediate danger interrupts the pose; a vanished target fails closed, and hearing-only warnings remain directionally uncertain instead of pointing at an invented target.

## 0.22.9 - Pathing obstacle coverage

- Audited Project Zomboid 42.20.4's grid-square, character, door, window, thumpable, pushable, stair, slope, sheet-rope, hazard, and native path contracts and consolidated them into a documented catalogue of 38 collision conditions. Standard modded objects inherit the same treatment through their published collision and affordance APIs.
- Expanded topology detection for transparent-solid tiles, concrete window/window-frame and hoppable-thumpable getters, obstructed doors, key-locked doors a companion can actually unlock, capability-checked tall walls, slopes, water, active fire, broken glass, explosive traps, and moving-list pushable objects. Follow slots and traffic yields no longer select water, fire, or live traps.
- Routed stairs and slopes through native path ownership, added native player sheet-rope climb/descent when a companion reaches a valid rope square, and preserved perpendicular door/fence handling. Normal paths reject fire and traps; survival-critical routes may cross them only with a large penalty, while broken glass remains possible but costly.
- Extended stuck evidence and square blacklisting so pushables and slopes are diagnosed as their real obstacle class instead of `unknown`. Added deterministic Kahlua coverage for the 38-entry catalogue and the newly supported obstacle states.

## 0.22.8 - Reliability playtest candidate

- Closed the seven correctness findings from the latest external review. Hostile-faction targeting now consumes the registry's actor contract and works in both directions for bandits and hostile households; immediate attackers reserve perception capacity ahead of stale distant contacts; the bounded perception scan advances a persistent horizontal/vertical frontier so no phase tail is omitted; and one explicit relationship contract now separates party/faction allies, protected neutrals, and hostiles across combat support, rescue, and friendly-fire checks.
- Base storage and maintenance targets now bind to a persistent object mod-data identity instead of a mutable square index, surviving index shifts while rejecting replacements and ambiguous legacy bindings. Work/rest/guard-style zones use one exact area-union containment test in both preview and commit, and camp areas cannot be removed while dependent configuration would be stranded. Successful route memory is now a cost-neutral A* tie-break instead of a negative edge discount; failure memory remains a positive penalty, and a deterministic Dijkstra comparison guards shortest-path correctness.
- Replaced the companion stomp fallback's guaranteed execution with a graded Build 42 impact model. A floor attack still waits for the native `AttackCollisionCheck`, but unverified placement is now a body hit rather than an assumed head hit, and the fallback never calls `setHealth(0)`. Verified head position, Strength, Fitness, endurance, tiredness, pain, load, foot injury, footwear type/condition, prior head impacts, and bounded variation determine damage; a critical hit multiplies damage instead of declaring death. A healthy equipped melee weapon is now normally used through Build 42's native player floor-swing state instead of being suppressed by the grounded-target branch; stomping remains situational when unarmed, preserving a nearly broken weapon, or too exhausted for a heavy swing. Weapon floor attacks rely exclusively on native collision damage, while the preflight-selected BareHands weapon supplies only the stomp fallback's hit contract. Native damage still suppresses all fallback damage, and the movement recorder reports the last stomp's source, zone, damage, critical result, footwear, and health change for playtest tuning.
- Fixed three movement/action failures found in the latest playtest log. A stalled logistics visual now has an active supervisor watchdog and rolls back instead of pinning the companion indefinitely, while newly gifted weapons such as a BreadKnife stay immediately accessible in root inventory. Open gates remain classified as doors even after their collision opens, and low or tall hoppable fences now trigger Build 42's native player fence/wall climb states from a perpendicular approach. Open-space A* now uses corner-safe eight-directional routing with an octile heuristic, removing the four-direction stair-step zig-zag without allowing diagonal corner cuts through walls, doors, fences, vehicles, or occupied geometry.
- Added an opt-in base-layout overlay. The Base view can now draw nearby zones as color-coded isometric ground boundaries and mark loaded storage containers with category-colored outlines and small labels; per-record controls emphasize one zone or container. Zone creation always shows a live two-corner preview, including red feedback when a non-area zone would extend outside camp. Rendering is restricted to the player's current floor and a 48-tile radius, uses a lightweight coordinate-only read model, caches object resolution, and clears every owned outline when disabled or leaving the game.
- Added automatic CQB fireteam roles. Stable doctrine, equipped-weapon, and personality signals choose a point fighter, assault members, protected ranged support, and a rear guard; that order now controls open formation placement and the existing one-at-a-time door/stair passage queue. The formation remains in column until the final nearby member clears the portal, pauses briefly before fanning out, and the rear guard keeps a low-frequency watch behind the squad. The Squad tab and movement recorder expose each assignment for playtest diagnosis.
- Added a deterministic multi-companion AI response harness covering ordinary, fully critical, and mixed parties at 1, 4, 8, and 16 companions. The decision dispatcher now materializes and sorts the registry only once per callback, caches critical classification across both lanes, services a newly critical actor immediately, predicts non-preemptible decision cost before starting another actor, and prevents critical actors from duplicating work through the ordinary lane. In the modeled 16-companion profiles, ordinary response is bounded to 80 ms, all-critical response to 48 ms, and ordinary response under mixed critical pressure to 80 ms, with dispatch p95 at or below 1.878 ms.
- Added persistent bandit camps as a second faction archetype. Rare camps begin appearing after day four under separate sandbox limits, scale from melee groups toward occasional armed leaders as the world ages, fight zombies through the shared combat engine, patrol without abandoning their camp, challenge visible player-group members before attacking, investigate hostile sounds, remember only the last seen square, and cannot see or track targets through walls or floors. Companions now acquire engaged bandits as human combat threats, and discovered camps use a distinct red house-and-name marker on the world map. The Factions and Debug views expose the camp type, threat tier, patrol state, manual spawn/loadout controls, and engagement controls without offering household trade, contracts, or recruitment.
- Prevented a live companion from being destroyed and reconstructed when Build 42 momentarily dropped it from its square's moving-object list. The existing integrity pulse now restores that exact actor's missing square membership before the health gate runs; the health gate also classifies both forms of world-placement loss as recoverable and will retain a recruit for another in-place retry instead of sending it through persistence respawn. This keeps the same body, clothing, inventory, and identity throughout the incident.
- Fixed removed companions leaving stationary shadows with old speech bubbles. Native teardown now clears the retained line with Build 42's valid empty-string contract (passing `null` threw inside `ChatUtility` before changing the line), clears the actor-owned speech refresh and every player chat channel, explicitly removes the actor from the cell update scheduler, and verifies all of them are gone before releasing bridge ownership. Any partial cleanup remains owned and retryable instead of reporting a false success and orphaning a render/chat shell.
- Fixed a follower continuing along its old straight native path while a changed moving goal was being recalculated. Releasing a native movement lease now first cancels `PathFindBehavior2` on goal change, timeout, or failure, and every follow-route cache uses the tighter moving-target drift threshold consistently, so the actor stops before yielding to the replacement search.
- Reorganized the companion UI around five stable primary tabs: Status, Orders, Squad, Loadout, and More. Status is now a short situation/relationship summary with essential conversation; deeper personal topics live in Journal, squad signals live in Squad, and Base plus private Debug tools live behind More with a visible return path. The world menu now uses one Living Fellows root, gives the selected companion at most two context-sensitive shortcuts, hides base construction outside camp, and asks for confirmation before dismissal. Manual NPC emote controls were removed from player-facing menus; contextual automatic emotes are unchanged.
- Made bandaging verify the wound actually changed before spending the dressing. The apply step treated a successful call to the game's bandage function as proof the wound was treated, then consumed the bandage -- so if the call returned without applying (an edge case with some item interactions), the dressing was wasted with no effect. It now reads the wound back and only spends the bandage once the part is actually bandaged, otherwise it rolls back and keeps the item. This shared check now covers both a companion treating itself and you hand-bandaging a companion.
- Fixed a companion's "last thing I did" record turning into meaningless text after a reload. The most recent downtime activity (its kind, label, and time) was saved by converting the whole record to a raw string, so after loading it showed as an internal placeholder instead of the activity. It is now saved and restored with its fields intact, and older saves that stored a plain string still work.
- Fixed non-emergency companions being starved of decisions when the whole squad is in a sustained emergency. The critical (grabbed/threatened) lane could consume the entire per-frame decision budget, leaving a calm companion with no turns at all. A small guaranteed ordinary turn is now reserved each beat -- given to a genuine non-emergency companion -- so it keeps thinking and moving even while others are fighting, without slowing the emergency responses.
- Fixed a group order that fails partway through leaving a companion in an inconsistent state. When one companion in a group order couldn't be committed, the others were rolled back -- but a base-duty companion could already have been released from its duty (order says base duty, duty roster says off), and a companion's work-job details (job kind and barricade side) weren't restored. The base-duty release now happens only after the whole group order succeeds, and the work-job details are included in the rollback, so a failed group order leaves every companion exactly as it was.
- Fixed a guarding or staying companion forgetting its assigned post after a reload. The guard/stay spot was only kept in the companion's live mod-data, which a reloaded companion doesn't carry, so after loading it treated wherever it currently stood as its post -- a guard displaced by combat when you saved would hold the wrong position. The post is now saved as part of the order and restored, so a reloaded guard returns to the spot you assigned.
- Hardened companion recovery so a companion whose native body keeps failing right after each recovery can't loop forever. The recovery introduced earlier now tracks how many times a specific companion has been retired and recovered; once that passes a ceiling it is quarantined (still saved and manually recoverable) instead of endlessly re-spawning, and a companion that stays healthy for a while has that history cleared. Recovery also no longer mistakes a companion whose cleanup is still finishing for a fully recovered one, so it doesn't drop the recovery early or risk a duplicate.
- Fixed a companion's real order and its "allow overload" setting not surviving a reload. Base-duty, work, and faction-duty orders were valid orders the game could assign, but the save-restore normalizer only recognised follow/stay/guard/regroup/retreat/wander and silently turned anything else into the default -- so a companion on base duty or a work job came back following, its return-to order was dropped, and the overload permission reverted. The normalizer now recognises those durable orders and carries the overload setting through, so a reloaded companion keeps the job you gave it.
- Fixed bandages carried in a bag (or beyond the first 100 items) being invisible to medical care, so a companion would tear up clothing -- or refuse to be hand-bandaged -- despite having bandages in a backpack or first-aid kit. Bandage search now looks through carried containers (bounded in depth and count, with cycle detection) and uses the bandage from the container it actually lives in.
- Fixed medical care sometimes reaching for the wrong item -- e.g. a bottle of alcohol or an unrelated item whose name happened to contain "steril" -- ahead of an actual bandage. Bandage selection now proves an item is a real dressing (a bandage, ripped sheet, or something the game marks as bandage-capable) before considering sterility or alcohol as a quality bonus, so non-dressings can no longer outrank a genuine bandage. This also applies to you hand-bandaging a companion.
- Fixed companions riding as "virtual" vehicle passengers occasionally being left stranded after you got out. If placing them back into the world failed once -- no safe spot right then, or a momentary spawn hiccup -- the exit was treated as handled and they were never retried until you happened to enter and leave that vehicle again. The runtime now keeps retrying placement for a bounded window after you exit, backing off temporary failures, and no longer relaunches a placement that is already in progress. The passengers were always kept in the save; this just gets them back out of the car reliably.
- Fixed later companions being starved of decisions when several are in an emergency at once. The critical (grabbed/threatened/downed) lane scanned companions from the same fixed order every beat, so under a tight frame budget the first few always got serviced and the rest could be skipped indefinitely. The critical lane now rotates through the party, resuming where the previous beat stopped, so every emergency companion is reached in turn regardless of where the per-beat cap or budget cut off.
- Fixed a companion's spare magazines losing their ammunition on save/load. Save recorded the round count only for actual firearms, so a separate loaded magazine came back empty and the companion no longer recognised it as usable reload supply. A magazine's loaded rounds are now persisted through its own ammo count (via a verified getter/setter) and restored exactly, at the inventory root or inside a bag. Existing saves are unaffected.
- Fixed a still-living recruited companion being permanently lost when its native body failed the runtime health check for too long. Once past the grace window the companion was removed and its recovery snapshot discarded with it, so the next save simply omitted it -- a permanent loss of the survivor and everything they carried. A living recruit is now given a **recoverable retirement**: before its native actor is torn down it is preserved into the save's recovery queue (keeping its id, inventory, wounds, and orders) and re-spawned automatically once its area reloads and the actor layer is healthy again. If it cannot be preserved at all, the removal is blocked and retried rather than deleting the companion. Actual deaths still remove a companion permanently. The health view is read-only and, unlike the Status view, was gated to the same arm's-reach distance (4 tiles) as opening a companion's inventory -- so for a companion following at any normal distance the menu option silently did nothing. Viewing health/loadout does not borrow the player's loot pane (only the explicit Open Inventory action does), so that view now uses a generous distance and opens for any companion the menu offers it for.
- Added: you can now bandage a companion yourself. Right-click a nearby wounded companion and choose "Bandage companion" -- your survivor walks over and applies a bandage from your own inventory over a short timed action. The option only appears when the companion actually has a treatable wound, you are carrying a bandage, and you are close enough, so it is never a dead click; the action re-checks on completion and applies the same verified, transactional bandage the companions use on themselves.
- Kept stealth (sneak-avoidance) routing honest over a long search (review 3.5). Such a search runs across several frames against the danger picture captured when it began; a threat that died or moved off during the search kept bending the route until it finished. The search now scores against a small danger overlay that is refreshed on a throttled cadence while it runs, dropping any threat whose actor is no longer a live danger, so the chosen route reflects threats that are actually still there.
- Made companion pathfinding scale better without changing the routes it produces (review 3.3). The A* open set was a plain array scanned end to end for the lowest-cost node on every expansion (and shifted with a remove), which is quadratic as searches grow. It is now a binary min-heap ordered by cost, then heuristic, then a stable insertion sequence, so it expands nodes in the exact same order as before -- identical paths, less per-search work -- keeping route planning inside its frame budget under group load.
- Fixed a companion continuing to read as "moving" after a native path finished on its own (review 3.1). When a path ended during the engine's generic update (reached its goal, failed, or was cancelled), the bridge's path-active flag was never cleared, so isMoving/hasPendingMovement kept reporting movement and the walk state lingered. The bridge now reconciles that flag right after the generic update against the version-pinned pathfinder's own status -- clearing it once a path that moved has stopped, or once a path fails to start within a short grace window -- so the companion settles to idle when it actually stops.
- Kept companion reaction time from getting slower as the party grows (review 2.1/2.2/2.3). One decision beat used to service a single companion in round-robin, so with N companions each one only acted every N beats and an emergency waited its turn behind everyone else. A decision beat now services several companions at once (up to a per-beat cap) and runs a **critical lane** first: any companion that is grabbed, has a zombie in melee/nearby, is downed, or needs rescue is serviced every beat at a tighter cadence, capped so one permanently-threatened companion cannot starve the rest. A grab is read live so it is never gated behind the ordinary cadence. Net effect: fights and grabs get near-immediate responses regardless of squad size, while a bounded frame budget is preserved.
- Turned the per-frame native schedule-repair scan into a bounded pulse (review 2.6). Keeping companions in the cell's update list only needs re-checking occasionally -- once added they stay -- so the full roster scan now runs on a ~250 ms integrity pulse and is forced immediately whenever the roster changes (a companion is added, recovered, or removed), instead of every single frame.
- Fixed a survivor household coming up a member short when a gear item could not be created. A faction member's starting gear failed the whole member if any single item type would not instantiate (a real save could not add `Base.Book`). The member now spawns with the gear that is available and records the items it could not add, instead of aborting.
- Stopped a companion locking into a "trying to rip bandages, never doing it" loop when a treatment could not complete. With supplies present a repeatedly failing treatment had no retry cooldown, so it re-attempted every tick forever; it now backs off and gives the wound up (clearing the action) instead of looping, and logs why the treatment animation did not complete so the underlying cause is diagnosable.
- Bounded the treatment approach so a companion that can never reach its patient gives up instead of navigating forever. A live-sandbox probe reproduced a treatment that returned "arrived" every tick (500+ times in nine seconds) because an unreachable or position-unavailable patient reads an infinite distance, so it never settled within medical range to start the bandage. The approach now times out after a budget (default 8s) and clears the treatment, closing another path into the same rip-loop symptom.
- Dead companions no longer linger in the infection-crisis list. A crisis whose subject has died or turned is resolved, and the active list now hides resolved crises (they remain in the crisis history), so only ongoing infections show.
- Leaving base duty now cancels any in-flight base job. A companion switched from base duty to follow no longer carries a queued, blocked base task (such as a barricade) around in the field -- the claim is released and the queued action cleared.
- Stopped the stomp/floor-attack path from spamming the log with a caught "attempted index of non-table" error every time it aimed at or cleared a downed target. It assigned the native targetOnGround field directly, which Kahlua cannot do; it now drives that field through a bridge setter (the same pattern used for the other native fields), so the downed-target reference is set and cleared cleanly.
- Fixed companions moonwalking -- playing the forward walk/run cycle while sliding backward or sideways -- when strafing, kiting, or backpedaling. The stock directional strafe animation was only used when a caller explicitly flagged the move as tactical; it now engages whenever the companion travels off its facing axis, which is the actual condition for backward/side animation.
- Fixed companions running off the map when retreating. A combat retreat preferred a remembered egress route (its far map-entry point) with no distance limit, so a single retreat could sprint clear across the map. A retreat now caps its distance and falls back to the nearby escape square when the remembered target is too far, keeping it a local break-contact move.
- Fixed a following companion running straight past you when you turn, continuing until a wall stops it. Its native movement path committed to a goal captured when the path began and only re-aimed once that goal drifted three tiles away (or a 6.5s lease expired), so a leader turning -- especially to run along a wall it was heading toward -- left the companion pathing into the old direction. A path chasing a moving target (following the player) now re-aims on a much smaller drift and holds a much shorter lease, so companions track your turns instead of overshooting.
- Fixed a teleport-recovered companion running off in a straight line (or not moving well) after being pulled back to follow the player. A recovery teleport dropped the companion onto a new square but left its navigation state -- native path lease, computed path, goal square, route memory, blocked edges -- pointing at the pre-teleport route, so it walked the stale path from its new position. Recovery now resets the navigation state, so the companion replans fresh from where it landed.
- Fixed every companion showing wounds on all body parts (all at severity 30) and trying to change bandages over its whole body forever, which filled its work queue and left it standing still (playtest 4 / "all limbs damaged"). Wound assessment read `BodyPart.IsInfected()`, which reports the character's Knox (zombie) infection -- the engine propagates that flag to every body part -- so a Knox-infected companion saw its entire body as infected. It now reads only the local, treatable wound infection (`isInfectedWound`); Knox remains handled by the character-level infection check and the infection-crisis system.
- Fixed companions reloading with their backpack left in inventory instead of on their back, and a follow-on vanilla `refreshBackpacks` error. A bag has no `getBodyLocation()` (that is for worn clothing); its worn slot comes from `canBeEquipped()`. Worn-item restore (persistence and logistics) now resolves the slot from `canBeEquipped()` when `getBodyLocation()` is absent, and no longer mistakes a reflection miss for a valid location, so bags are re-worn instead of dropped to inventory.
- Stopped a large squad from oscillating combat targets by giving each fighter a proper engagement lease on its zombie (review 4.4). The old ~450 ms claim expired between an actor's combat decisions once the party grew, so two companions would trade the same target back and forth. The lease now spans the worst-case time before a fighter is serviced again (~2 s), is refreshed on every offensive action, and is released the instant its owner switches away, disengages, or dies -- so a committed attacker holds its target while it is engaging without stranding a claim on an abandoned or dead one.
- Made starting an action atomic with dispatching a queued urgent intent (review 2.5). Beginning a companion action first services the actor, which can dispatch a waiting urgent intent (like an emergency retreat) whose handler takes ownership; the same call could then stack or preempt a normal action on top of the urgent it had just launched. Beginning an action now detects that an urgent was just dispatched and defers to it, so exactly one owner starts per urgent dispatch.
- Gave each companion decision a stable identity so "patch myself", "patch the player" and "patch a hurt ally" are no longer treated as the same choice (review 2.4). They previously all counted as the generic "medical" decision, so the state-stickiness that prevents flip-flopping -- and the fallback that tries a lesser option when the best one has no action -- could not tell them apart, and a companion that couldn't treat itself would not fall back to helping someone else. Each candidate now carries a distinct key (kind plus mode and target), so hysteresis and fallback act on the exact decision.
- Surfaced the native swing/floor-attack collision capability instead of failing it silently (review 4.3). The bridge could report ready while the combat-collision reflection was missing, which left a combat companion swinging without ever landing a hit and no way to tell why. The bridge now exposes explicit combat-collision and floor-attack (stomp) capability flags; the support/health view reports a degraded combat state and warns once when the collision path is unavailable, and a real-JAR test asserts both capabilities resolve on the shipped build. A missing floor attack degrades only the stomp, not general melee or ranged combat.
- Made incoming zombie attacks edge-triggered so each swing wounds a companion exactly once (review 4.7). A zombie's attack state -- and its "success" outcome afterwards -- stays true for many frames, so the previous per-frame check re-applied the same swing repeatedly, held off only by a fixed time cooldown that in turn swallowed a genuinely fast second swing. Each swing is now resolved once on its rising edge and held until the zombie leaves the attack, so a slow attacker can't double-wound and a fast attacker's second swing still lands.
- Fixed zombies walking up to a companion and then just standing there instead of attacking. The code that keeps a zombie's "recently seen target" clock fresh for a non-local companion (stock vision only refreshes it against the local player array) wrote the native field directly, which throws in Kahlua every frame and silently never applied — so the zombie kept lapsing out of its swing. It now drives the native `setTargetSeenTime` setter, so zombies commit to attacks (and bites) on companions again.
- Fixed a companion's menu roster entry breaking (and spamming the log every UI refresh) once it had accumulated enough relationship memories. The roster summary copied the companion's entire memories array, which is nested one level deeper than the summary's copy depth and grew past its value budget, so the bounded-copy guard threw "stable value limit exceeded" on every refresh at around thirteen memories -- leaving that companion's roster data unavailable. No summary reader used the array (the memory view reads the live memories directly), so the summary now carries just a bounded memory count.
- Fixed a teleport-recovered companion being permanently despawned ("body never shows up again"). When a follower that had unloaded was teleported back to the player, the runtime health gate re-checked native validity on the same tick and, if it had not yet settled, removed the companion outright with no retry. Native validity dips transiently for a few frames after a teleport re-seats the actor on a fresh square, so the health gate now tolerates a bounded settling window (default 1.5s) and only tears down a companion whose native state stays broken past it -- a genuinely dead actor is still retired immediately by the death path.
- Fixed companions freezing for minutes at a fence or wall after teleporting in to follow the player. A non-local companion teleported mid-climb never finishes the climb animation, so it stayed in a native "climbing" state that navigation could only wait on -- looping forever without moving. A climb that outlives its timeout now exits through Build 42's normal `PlayerActionsState`, invoking the vanilla climb state's cleanup for collision and animation flags, verifies that `isClimbing()` cleared, temporarily blacklists the unfinished edge, and reroutes. A rejected native transition receives only bounded attempts before the route enters terminal recovery instead of spinning forever.
- Fixed companions freezing permanently in a "kneel treat"/"rip clothing" pose after a medical action was interrupted (reported as "Urgent already queued, just stands still locked up" and companions stuck at treat-wound). An interrupted native visual action left a dead record that kept reporting as a live activity, so the urgent-decision path re-queued forever and the supervisor's urgent dispatch stayed blocked, while the interrupted kneel pose was never reset. A stopped/interrupted visual is now self-healed the moment its status is read: it is cleared (which also resets the model pose) and reported as idle, so the companion re-decides and moves instead of locking up.
- Added one actor-wide supervisor for movement and timed actions, with explicit ownership, completion, cancellation, retry, rollback, and support evidence.
- Fixed drawn melee weapons failing to swing: the bridge now exposes and verifies Build 42.20.4's native `AttackType`, the action adapter performs the real player attack preflight/authorization, and melee followers safely close the final gap instead of kiting forever.
- Fixed companion (and hostile-faction NPC) melee swings connecting but dealing no damage: Build 42's swing-collision anim event only resolves a hit for the local player, so a non-local actor animated and found targets but never applied damage. The native actor now drives the collision check itself on that event, using the `AttackType` the swing animation carries so the hit passes the engine's stance filter and lands.
- Companions now clear a jammed firearm by racking it (the same action the player's firearm menu uses) before firing or reloading, instead of standing on a dead gun. Verified end to end alongside firing, magazine reloads, and reusing a reloaded weapon.
- Restricted the "catch up to the player" chunk-unload recovery to following companions. A companion set to stay, guard, or base duty is no longer teleported across the map when the player walks out of range; its record is kept intact so it reloads at its post when the player returns.
- Fixed a teleport-recovered companion appearing to vanish: it still showed on the minimap, could be looted, and drew zombies to its tile, but stood invisible and never moved. The recovery restored the actor's square and render model but never returned it to the cell object list the update scheduler iterates, so it was never ticked (which also let its render alpha fade out). Recovery now reschedules the actor, so it moves and stays visible immediately after a teleport.
- Fixed zombies ignoring companions — following them but never biting. Build 42's zombie vision only scans the local `players[]` array, so a detached companion is never "seen": its target-lock decayed every frame (the zombie just walked toward it) and, even when a swing resolved, the bite is written by the victim's local-player-gated processing that never runs for a non-local actor. Companions now refresh the same seen-flesh timer continuous vision keeps (holding the lock without altering zombie AI) and take real BodyDamage wounds from a landed attack — bites can infect and turn them, while scratches and lacerations wound and bleed without infecting.
- Streamlined the companion panel from nine tabs to five (Status, Orders, Loadout, Base, More): merged the Gear and Health tabs into one Loadout page, moved Groups/Factions/Journal/Support behind a "More" launcher, dropped status readouts that duplicated other tabs, and collapsed the two overlapping combat controls (a per-companion stance selector plus a separate team doctrine selector) into a single per-companion combat selector with an "Apply to whole squad" button. The doctrine still cascades to the underlying stance and hold-fire, so behavior and saves are unchanged.
- Added zombie pull-downs: when enough zombies pile onto a companion at once, they can grab and drag it to the ground (resisted by the companion's traits), pinning it while it is torn at. A pinned companion cannot act and cries out for help; there is a grace window to save it — thin the swarm and it is freed, bloodied but alive; leave it and the pack drags it down for good.
- Companions now finish a downed zombie with a head stomp: they step onto the zombie's head square (`getHeadSquare`) and stomp the skull — the lethal spot — for a clean kill, while a stomp landed anywhere else only wounds and keeps it pinned. The finisher's damage is applied once, only after the native swing has actually started, so a rejected or retried stomp never harms the target, and it is the sole damage owner (Build 42's floor attack never resolves a downed target for a non-local actor).
- Hardened the companion↔local-player boundary and grab handling after an external code review: the engine's standalone `postupdate()` pass now runs inside the same local-player snapshot/restore as `update()` (an unguarded post-update pass could leak player-indexed ownership and disturb the real player's hotbar/inventory), while nested post-update calls stay under `update()`'s existing guard so the multi-frame swing animation is left intact; a companion that boards a vehicle or is removed/reset while grabbed now has its pin cleared so its decisions resume; and the zombie pull-down "pile" only counts zombies actually committed to that companion (tolerating brief target flicker) instead of every zombie in range, so a swarm attacking the player no longer drags a bystanding companion down.
- Companion timed actions (work/reload/etc.) are cancelled by removing only the Living-Fellows-owned action instance instead of clearing the whole native timed-action queue, so an unrelated mod's action queued on the companion is never dropped.
- Made the global `ISInventoryPage` container hooks argument- and return-safe: the `selectContainer`/`setNewContainer` wrappers now forward every argument and preserve every return value (including multiple returns), so a Build update or another inventory/hotbar mod that adds parameters or returns extra values is no longer silently corrupted.
- Companions are no longer frozen in place by low health. Knox infection and injuries now just lower a companion's health and it keeps acting like a player — moving, fighting, fleeing, and being bandaged — until it dies at zero health or turns at terminal Knox, instead of being forced into an immobile "downed" state at low health (which also left it standing frozen rather than reacting). Any companion still stuck in a legacy downed state stands back up.
- Fixed companions and faction members reloading naked (their clothing left in inventory): Build 42's `setWornItem` takes an `ItemBodyLocation` object, but restore/equip/bandage code passed the persisted location string, so the native call found no matching overload and silently dropped every worn item. Those calls now resolve the location from the item's own `getBodyLocation()`, so saved clothing (and bandages) are actually re-worn on load.
- Companions no longer decide to reload on ammunition they cannot actually use: the reload check now matches a magazine of the weapon's exact magazine type (that still holds rounds) or loose rounds of its exact ammo type, instead of accepting any item whose name merely contains "ammo"/"bullets"/"shells" — which previously matched the wrong calibre or an empty magazine and produced repeated failed reload attempts.
- A companion that starts to swing but has the attack rejected during preflight (equip not ready, weapon not attack-ready, authorization unavailable, etc.) no longer stays unnaturally locked facing a stale target: every rejected attack now clears the precise aim target, floor-aim, and downed-target state through one structured cleanup path instead of leaving the native actor re-facing the old target every frame.
- Borrowing the player's loot pane to show a companion's inventory is now a reversible transaction: the pane's prior container, visibility and collapsed state are snapshotted and put back when the companion panel closes or minimizes or you leave the Loadout tab — but only while the pane still shows the companion container, so a container you deliberately opened afterwards is left alone.
- Fixed the intermittent companion vanish (and the "flaky" ranged/melee failures that were its downstream symptoms) at the root: the per-frame locomotion speed refresh (`updateMovementRates` → `calculateWalkSpeed` → `calculateSneakLimpSpeedScale`) reads a limp/sneak animation-variable slot that is momentarily null on the non-local companion **while it is limping from a leg wound**, throwing every frame, failing the whole native update, and tripping the health gate into a remove+respawn. That non-critical speed refresh is now guarded, so a limping companion keeps updating instead of disappearing. Verified with eight consecutive live-sandbox runs: zero removals, zero animation NPEs, ranged fully reliable (previously it failed roughly one run in four to six).
- Melee companions now swing from a distance keyed to their weapon's actual reach instead of a fixed gap: a short blade closes in to connect while a long blade holds a safer gap and still lands, and a companion backs off to reopen its swing range when a target crowds inside it — so it keeps kiting distance yet actually hits, instead of missing with short weapons or over-closing with long ones.
- Fixed on-foot ranged companions drawing and swinging a melee weapon: the ranged-support doctrine now selects the firearm whether or not the companion is seated, so an approaching zombie no longer flips the pick to melee when the saved weapon priority is stale.
- Fixed companions becoming invisible while still present (visible only on the minimap, "body never returns" after a teleport or chunk reload): the native actor now forces full render opacity each update, since the vanilla visibility fade never raised its alpha.
- Fixed companions being under-simulated and, when stationary, effectively frozen (idle animations, attacks that started but never landed, "just standing there doing nothing"): a manually constructed non-local actor was only placed in the cell's deferred add list, so Build 42's update scheduler stopped ticking it. The runtime now keeps every live companion in the cell object list each frame, so they are simulated like normal characters and melee swings resolve their hit.
- Fixed a companion vanishing mid-fight and returning as a fresh, unequipped body: a per-frame native diagnostic read an animation variable whose slot is momentarily null on the non-local actor, and the resulting exception failed the runtime health gate, which removed and respawned the companion. That read is now guarded, and a recoverable native-update exception is tolerated for a bounded window (the local player is always restored first) instead of tearing the companion down on the first hiccup.
- Made medical care, downtime, scavenging, logistics, vehicle seating, equipment, and loadout changes transactional instead of applying partial effects.
- Made in-combat self-bandaging low priority: a companion no longer stops to patch itself while a zombie is attacking it in melee range (or while pinned with no way out). It fights or repositions first and treats the wound only once at least semi-safe; a critical wound still drops it into the downed path.
- Hardened navigation recovery with bounded retries, temporary failed-edge blacklists, native blocker classification, and detailed recovery evidence.
- Made bootstrap hooks, runtime startup/reset, registry writes, return-tuple handling, and mutable record ownership transactional and idempotent.
- Replaced partial save copies with strict path-aware copies. Uncopyable envelopes block overwrite, while copyable invalid records and failed subsystem documents remain quarantined and recoverable without losing their untouched raw value.
- Added bounded restore backoff and manual retry for deterministic incompatibilities.
- Kept failed native cleanup actors reachable and retryable, and hard-gated every reflection-dependent Build 42.20.4 method before spawning.
- Fixed the standalone `Install.bat`/`Uninstall.bat` failing with "Illegal characters in the path" no matter where the zip was unpacked: `%~dp0` ends with a backslash, so passing a bare `"%~dp0"` made the trailing `\"` an escaped quote, and PowerShell swallowed the rest of the line into `-ProjectRoot`. The wrappers now strip the trailing backslash before handing the path to the installer, and a test guards the wrappers against reintroducing the pattern.
- Rebuilt local/native installation as one hash-verified transaction with rollback at every commit boundary and safe refusal of ambiguous legacy launcher state.
- Unified configuration views, provider identifiers, scheduler metrics, faction limits, Java/Lua list access, and checked transaction helpers.
- Bounded the dynamic perception cache with incremental expiry sweeping, and added source-only CI plus a trusted real-JAR compatibility workflow.

## 0.22.7 - Public playtest candidate

- Added capability-aware combat readiness using injuries, endurance, panic, pain, fatigue, stress, morale, carry load, skills, weapon quality, support, threat directions, footing, and escape quality.
- Improved target distribution, stamina preservation, side/rear threat priority, shove-and-ground decisions, melee spacing, kiting, and retreat selection.
- Added deliberate firearm sight-picture timing without delaying immediate defensive fire.
- Hardened movement ownership, choke-point reservations, native path telemetry, obstacle memory, stuck recovery, escape priority, and Copy player movement.
- Expanded varied, situational English dialogue and combat calls with safe cadence and real sound consequences.
- Added persistent households, faction relations, contracts, recruitment trials, living bases, grief, personality, and transactional save schema 2.
- Added the public standalone Windows package with reversible `Install.bat` and `Uninstall.bat` support. The installer never modifies `projectzomboid.jar` and verifies launcher rollback in an isolated build test.
- Retained Steam Workshop support through ZombieBuddy 2.3.3 or newer.

Earlier implementation history and subsystem-level changes remain documented in [SurvivorCompanion/README.txt](SurvivorCompanion/README.txt).
