<!-- SPDX-License-Identifier: MIT -->

# Real sandbox harness

`-SoloMeleeProbe` records one real Base Watch fighter against 0..5 native
zombies, using fourteen melee weapons. Cases are weapon-major: crowbar 1..6,
bat 7..12, axe 13..18, hand axe 19..24, wood axe 25..30, machete 31..36,
hunting knife 37..42, hammer 43..48, lead pipe 49..54, crafted spear 55..60,
plank 61..66, sledgehammer 67..72, wrench 73..78, kitchen knife 79..84.
The default remains 1..60; the appended cases preserve the earlier IDs.
`-SoloMeleeTrialSeconds` sets the observation cap per fight (30..300 seconds,
default 90). This extends measurement only; native mechanics are unchanged.
Use `-SoloMeleeStartCase` / `-SoloMeleeEndCase` for a range, or
`-SoloMeleeCases '4,10,40,53'` for selected cases in that order. Each case gets
a fresh fighter, fixed skills, full starting endurance and a full-condition
weapon. Measurement makes no stat refills or equipment grants. Only initial
native detection is seeded; zombie pursuit, collision and damage remain native.

Run comparisons with `-LivingFellowsOnly -IsolatedSourceBridge -LowImpact
-EngineSound`, the same explicit `-SeedSave`, and fresh clones for each repeat.
`-SourcePayloadProjectRoot` selects an unchanged older release while retaining
the current test fixture. Static corpse removal requires all 2,025 cleanup
squares loaded and reads the native static lists back before the next case.
The result CSV and motion/contact traces are written as `solo-melee-*.txt`
under the clone's `Lua/LivingFellowsHarness` directory. Recorder PASS means
complete measurements; combat acceptance must separately inspect outcomes,
health, retreat and spacing. Extended traces include the actual model skill,
perk, weapon cost and lowest endurance; results also record breakage and the
final held item. `scripts/Test-SoloMeleeFixture.ps1` tests cleanup and stable
case mapping and observation limits with old-cleanup, old-roster, old-limit,
old-withdrawal and old-receipt
negatives. The specialist
`scripts/Test-OpenGroundMelee.ps1` verifies footwork, skill lookup and heavy-tool
fatigue assessment and floor-finisher execution with sixteen individual
reverted-fix negatives, including the stalled waiting gap, both premature
heavy-tool withdrawal penalties, the conflicting prone-threat veto and the
blocked-rear-lane alternative, short-blade recovery clearance and the bounded
diagonal escape, matching full-lane steering clearance and short-blade control.
WITHDREW requires a continuous five-second retreat moving at least eight
metres outside the original 26-metre radius. A short spacing episode after
long kiting does not end measurement; all cumulative retreat time remains in
the results alongside maximum episode duration/displacement.
Zombie receipts are unique text values that survive serialization; missing or
wrong receipts still invalidate a trial rather than crediting another zombie.

`-SkillTrainingProbe` gives one fresh companion real vanilla work through the
production native actions: sowing a camp plot (recorded as the player's, which
the observer then harvests for its own Farming XP), chopping a loaded tree,
harvesting a crop it planted and one the player planted, collecting an egg,
shearing and milking a ewe. It also makes the mod's own fishing and
stitch-removal award calls and applies a skill-book multiplier. Each step must
raise the expected perk while the observer's XP stays unchanged outside its
own harvest. The stage then saves.
Run `-SkillTrainingResume -SeedSave <the stage clone's save>` to require the
same XP and the book multiplier after a real reload. Solo melee and firearms
results include each fight's XP gains.

`-InventoryExchangeProbe` checks API 1.4's item exchange on real
inventories. One fresh companion beside the observer gets a saw, a hammer, a
favourite saw and a school bag holding nails; `SC.CompanionExchange.list` must
count only the free loose items. A two-way exchange must move the exact
objects with their mod data, and a repeated receipt must move nothing. A third
exchange forces its rollback to stay unverified (the probe wraps
`SC.GameplayUtil.call` for that one item), so the receipt saves as pending. The
observer's loose items go to the floor first when it carries its whole
capacity. Run `-InventoryExchangeResume -SeedSave <the stage clone's save>`:
both receipts must come back, recovery must return the item with no add-on
loaded, and the same request must then run again. LF rebuilds companion
inventories from its own save, so the resume matches companion items by the
probe's mark rather than native item ID.

`-CompanionControlProbe` checks API 1.4's companion control on a fresh
companion beside the observer, with the decision loop running normally. Built-in
orders must change the order (inside the camp, stay becomes camp duty), a wave
must reach the native emote variables, and a move to a blocked square must be
refused without touching the order or its serial. A move five to seven meters
away must reach native arrival, call back once and leave the companion holding
there; a move nine to fourteen meters away must read `interrupted` /
`order_changed` after the player's Follow order. A three-stop route must report
`move.reached` for points 1, 2 and 3, hold at least 3 s at the second stop
while the wave plays, and arrive at the third. A two-point loop must reach
round two, and `stopMove` must end it as `interrupted` / `move_stopped` with
the callback already run.

`-PlacesProbe` checks API 1.4's places on the real map. The player's own spot
and a spot 150 m east must be described in the approved word forms, and the
player's spot must name a street from the game's street data. A 2 m circle 8
to 12 m away must call back once when the harness places the player inside,
stay quiet while the player stays, call back again after the player leaves
and returns, and stay quiet after `unwatch`.

`-EscortProbe` checks API 1.4 escorts on a real stranger. Only in that run, a
test add-on registers on the 1.4 preview while the game loads, then spawns its
own stranger beside the player. It escorts them to a spot 5 to 16 m away down
a clear line, which closes the stranger's orders with the lock line while Talk
stays open. The harness places the player at the spot, and LF's own follow
must bring the stranger inside the 3 m circle. They must arrive, become a
stranger holding the spot with a fresh 24-hour stay, stay put when the player
leaves, and end a second escort as interrupted when the add-on stops it.

`-ClearProbe` checks API 1.4 zombie clearing on the real map. A test add-on
registers on the 1.4 preview while the game loads. The harness spawns zombies
3 to 8 m from the player, on squares the player can see and squares they
cannot, plus one 14 m away, then clears a 10 m circle around the player. Every
decision the pass makes is recorded: each removed zombie must have been
clearable, each one left must not, the zombie outside must stay, and the event
and the callback must report the same counts as the world. Then a hidden
zombie is put 1 to 2 m from a free spot, which makes the spot fail the arrival
check, and a spawn there with `clear = 5` must arrive with the zombie gone.

`-DoorProtectionProbe` checks API 1.4 door protection on a real building 15
to 40 m from the player. Of the first twelve it finds, it picks the one with
a double door, an unseen closed door or window it can open, and an
unprotected inside door, in that order. The surplus of the seed player's
load is taken out of the clone first. The harness opens one unseen outside
door (or window), then a test add-on protects the building: every door and
intact window must be locked and strengthened, every part of a double door
too, and the opened one closed. Four door-using zombies (the sandbox setting,
applied with `DoZombieStats`) thump the front door for a minute, three
outside and one inside, through the engine's own `Thump`: it must never open
or break. Worn below its own health plus 2000, the door must be topped up by
the 1 s services slice (at least one run counted from the wear). Two controls
must open: an unprotected inside door, and the front door itself after
release, each for one door-using zombie. On 42.23 the game opens the door and
then throws on the missing player in `IsoDoor.ToggleDoorActual`, so the probe
judges the door, not the call. Release must give every object its own health
and lock back; thump damage below a door's own health stays. A room
protection must keep all its doors locked when the player comes within 12 m
(an outside door of the room waits too), put everything else back, and
unlock a door when the player stands at it. Last, the building is protected
again, 50 pulses are timed (the time per object, projected to the most a
pulse may visit, must stay under 1 ms), and the game is saved. Run
`-DoorProtectionResume -SeedSave <the stage clone's save>`: the protection,
the locks and the strength must come back, and walking within 12 m must put
every value back.

`-PlacedFolkProbe` checks API 1.4 placed Folk on the real map. A test add-on
registers on the 1.4 preview while the game loads and defines Walt Tester at a
fixed home in a two-storey house about 190 m east of the seed camp
(12093,6729,0; `-PlacedFolkHome x,y,z` moves it), radius 12, `protect = "building"`, `clear = 8`, and a second
placed Folk far away that is never visited. Households, bandits and arrivals
are off and the random Strange Folk pool is held quiet. Beyond 100 m nothing
may happen. The player is put about 40 m west of the home; while the house loads,
LF's own house picker must refuse it as reserved. Then the Folk must appear
once, inside the radius, on a square the player could not see, after one
clear at the home, with every door and window of the house protected, and
walk to the home square. A zombie placed in the Folk's room, 2-4 m away and
aimed at the Folk, must be killed (the probe hands the Folk a bat) and the
Folk must walk home, never farther than 15 m from it. A NOTE line
`placed_pulse_cost` gives the slowest placed pass, the activation pass and
the time of each step. Within 12 m of the house the protection must end. Killed, the
Folk must read dead, and 25 s later must not be created again; the game is
saved. Run `-PlacedFolkResume -SeedSave <the stage clone's save>`: after the
reload the Folk must still be dead and not created again, and the unvisited
Folk must still wait with nothing saved. `-PlacedFolkRemoved` with
`-PlacedFolkResume` loads the clone with the placed add-on gone and another
add-on in its place: nothing may appear, the dead Folk's ending must stay in
the ledger, and the other add-on's placed Folk must still be ready. Reloading
that clone with the add-on back must find the Folk still dead.
`-PlacedFolkDormant N` (up to 32) instead defines N placed Folk in wake range
that can never appear, half ready but standing in the seed camp, half waiting
for world day 9999, and times the real placed pulse a minute in (performance
runs; compare `-ObserveSeconds 120 -ObserveMenusClosed` runs with and
without it).
`-PlacedFolkSurvey` stops after the house loads and prints both floors of the
house and its yard as a character map (rooms by letter, walls `#`, doors `D`,
windows `W`, stairs `S`, the home `H`), to choose route points from.
`-PlacedFolkRoute` (0.27.468) gives Walt `moves = "route"` instead, with no
protection: four points in the house's open ground-floor room and out of its
east door, a 4 s wait with the `wavehi` emote at point 2, a line at point 3,
hours 6 to 22. At noon, with the player in the yard within 16 m of every point,
the Folk must reach every point in order, each within 1.3 m and none skipped,
hold point 2 for at least its 4 s, wave there, and say point 3's line, never
twice within 10 game minutes; no two of the Folk's updates in that time may
be 5 s or more apart (after that the round starts again at the nearest
point). At 23:00 they must walk home and hold it for
15 s with no route step; back at noon they must start again at the nearest
point (home) and go on to point 2. A zombie in their room must be killed, and
the round must then go on in order. A NOTE line `placed_route_cost` gives
the time of the Folk's behaviour update (the route style) and of its
navigation calls, and `placed_route_phase_cost` the same for each phase; the
off-hours hold is the plain walk home, a baseline.

`-AddonHouseholdProbe` (0.27.469) checks API 1.4 add-on households on the real
map. A test add-on registers on the 1.4 preview while the game loads and
defines two households: `testers`, placed at the probe house (12093,6729,0),
radius 12, `protect = "building"`, with Ida Tester (leader, her own loaded
pistol), a watchman with only a bat as his kit, and Hank Tester (builder, a
kit of a hammer, three planks and six nails); and `drifters`, two men, random.
Strange Folk, bandits, encounters and first meetings are off, households are
on, and LF's own daily roll is held from the first tick (the seed save's
"rolled today" mark is cleared). At the camp, 194 m away, the placed household
must wait. LF makes households only in houses the player has never seen, and
the seed save's player has seen West Point, so the forced roll (400 samples,
two tries a town) runs in Rosewood, then Muldraugh, then Riverside, each once
the ground 60 m around has loaded: it must make the drifters, not LF's own
household, in a house that is not the placed household's, and two male bodies
with LF's own gear (a hammer, planks, nails and a role weapon) must appear.
The player is then put 40 m from the probe house and LF's picker must refuse
it as reserved. Released, the placed household must appear once with its
label, roles by order and names, every body asked for on a square of the house
no player could see, Ida with her pistol in hand and none of LF's gear, the
watchman with only his bat, Hank with exactly his kit, all three with the
household's family name (a nameless member draws a first name and takes
"Tester"), and every door and window protected. Within 240 s Hank must start a
barricade and use one of his own planks (nobody else has a hammer). The game
is saved. Run `-AddonHouseholdResume -SeedSave <the stage clone's save>`: both
households must read the same and neither may be made again.
`-AddonHouseholdRemoved` with `-AddonHouseholdResume` loads the clone without
the add-on: both households must leave once nobody can see them (five
`person.left` with `addon_missing`, three placed and two random), the
protection must be put back with no marker left, and the ledger must keep both
for a return.

`-AddonCampProbe` (0.27.470) checks API 1.4 add-on bandit camps the same way.
The test add-on defines `raiders`, placed at the probe house, radius 14,
`protect = "building"`, with Rex Raider (leader, his own pistol), a woman with
only a bat as her kit and a man with no gear; `rovers`, two men with no gear,
random; and one conversation. Strange Folk, households, encounters and first
meetings are off, bandit camps are on, and LF's own camp roll is held from the
first tick (the seed save's camp roll marks are cleared). The default camp
limit must read three. The forced camp roll runs in the far towns as for
households: it must make the rovers first, armed by LF's rule for the day
(melee before day 14, mixed to day 30, armed after; LF's gun only for the
leader of an armed camp), with LF's camp gear. Released 40 m from the probe
house, the placed camp must appear once, unseen, with its label, roles, names,
an armed camp's pistol and no LF gun holder, Rex with only his pistol, the
woman with only her bat, the third with LF's camp gear and no gun, the house
protected, and LF's camp count unchanged (placed camps don't count). The
add-on can read the woman with `people.get` but `dialogue.open` refuses her
(`person_unavailable`). At midday with a patrol made due, every patrol leg
must lie within the radius and nobody may go more than 3 m past it. The woman
is then taken prisoner through LF's own prisoner step (the probe sets her
surrender): one `person.left` with `captured`, and `groups.get` reads her as
`prisoner` with her person. The game is saved. `-AddonCampResume -SeedSave
<the stage clone's save>` must read both camps the same, the woman still a
prisoner, and make neither again; `-AddonCampRemoved` with it must see both
camps leave unseen (four `person.left` with `addon_missing`), end `dispersed`,
put the protection back and keep both in the ledger.

`-AddonStandoffProbe` (0.27.471) checks API 1.4 standoffs on real strangers.
A test add-on registers on the 1.4 preview while the game loads. The seed
save's own companions are told to stay where they are and the player moves to
open ground 28 to 60 m away (at least 20 m from all of them: a crowd round one
robber blocks every melee swing). The player is emptied to worn clothes (the
seed saves were played with an unlimited weight mod), gets two bandages and
three tins of beans, and the add-on spawns a companion with a bat
2 m away and two of its own strangers 7 to 10 m away down clear lines. They
rob the player for the two bandages (`seconds = 30`): through the challenge
and the demand the companion must hold fire and the robbers must not be
hostile to the player; the menu row must appear and paying from it must end
`paid` with one callback and one `standoff.finished` carrying both robbers and
two bandages, the player holding none. The player is moved 13 to 16 m off;
within 60 s the robbers must carry both bandages and be walking off. A third
stranger demands LF's own toll; at the demand the player is moved to an
indoor square 20 to 50 m away none of them can see, and within 20 s the
standoff must end `fled` with the robber walking off. A fourth (`after =
"stay"`) reaches the demand, the companion holding fire, and the game is saved
mid-demand. `-AddonStandoffResume -SeedSave <the stage clone's save>` must
read the standoff still `pending` once the robber and the companion are back
(up to 60 s), show the menu row again, and refusing from it must end `refused`
with the event (waited for up to 20 s; the delay is printed), the companion and
the robber now hostile to each other and the robber to the player. The player
then stands 2 to 4 m from the robber on a clear line; the companion's own
human threat must be the robber and within 60 s the robber must be hurt. The
player has god mode throughout.

`-AddonStandoffCrowd` (0.27.472) checks that a crowd round one person still
lands its blows. The seed save's own companions are told to follow, the player
moves to open ground 8 to 60 m away and is emptied to worn clothes, and at
least two of them must come within 8 m (up to 90 s). A new companion with a
baseball bat and one robber with a crowbar appear; the robber demands two
bandages and the player refuses from the menu and stands 1 to 2 m from them.
For up to 45 s, or until the robber is below 35 health and breaks off, it
counts every drop in the robber's health whose striker (`getAttackedBy`) is a
companion, and samples each companion within 3 m of the robber. At least three
must ring the robber, at least two companion blows must land, and no companion
may hold its swing for a friend in the blow (`friendly_in_attack_lane`) for
more than 8 s without a break. A line every 3 s gives each companion's
distance, decision, hostility, weapon and who stands in its swing.

`-AddonNpcProbe` (0.27.473) checks API 1.4 `lf.npcs.define` on the real map. A
test add-on registers on the 1.4 preview while the game loads and defines NPCs
by the mod data key `LiveProbe_NPC` with the hostile key `LiveProbe_Hostile`.
The seed save's companions are told to follow, the player moves to open ground
and is emptied to worn clothes, and has god and ghost mode, so the engine's
zombies leave the player alone. The probe plays the other mod: its zombies
appear 2 to 3 m from a companion and at least 3 m from the player (a player
within about 1 m of a person stands in every companion blow; should a struck
body walk within 2.5 m of the player, the player steps 4 m away), and it
clears each marked body's target every tick, as that mod would hold its NPC
back (left alone, the zombie inside goes for a companion, which rightly makes
it hostile). A plain one must take a companion blow within 30 s (the control).
A marked one must take no blow for 15 s, read as neutral in `lf.npcs.status`,
and appear in a companion's protected list. Then the player stands beside it
and the probe sets the player's attacker mark to it, as a bite does (no Lua
event fires): within 4 s Living Fellows' one-second pulse must read it as
hostile; the player steps 3 to 5 m away to a square with a clear line to it
(companions answer what they can see) and a companion blow must land within
30 s. A second marked one with 4 health and its hostile key `true` must
take a blow within 30 s and read as hostile. Then the key goes off: if it
never marked anyone in the party (a party member's attacker mark changed to it
during the step), no blow may land from 4 to 14 s later and it must read
neutral; if it did, it must still read hostile (self-defence) or have been
fought to death. With the mark gone it is an ordinary zombie again (skipped if
it died). Then two more marked bodies with the hostile key `true` must each
take a companion blow within 30 s: one left free to walk and attack, as a real
hostile NPC does, and one made still with `setUseless(true)`, as zombie-NPC
mods often switch the zombie AI off. A blow is a drop in health whose striker
(`getAttackedBy`) is a companion; a line every 3 s gives each companion's
distance, decision and intent; within 2 m, who stands in its blow; within
7 m, whether its perception holds the body as the threat, whether it can see
it, and whether a wall stands between them. Each struck step ends with a
tally of the intents of companions within 3 m and a count of companion swings
within 3 m and of the engine's hit events on the body. Each swing gives its
distance, the body's state and the weapon the engine used (BareHands for a
swing turned into a shove), and since 0.27.474 the distance it began at and the
time to the hit point (`from0.72@302ms`). A `_follow` note then sums up the time
companions spent on `hostile_leaving_reach` (following a body no blow would
reach in time): how long, how fast each went, and the gap. A follower at the
body's own speed for seconds on end is not closing in. During the calm step the probe also watches
whether the NPC itself bites someone, which rightly keeps it hostile.

`-AddonNpcChase` (0.27.474) uses the same add-on for a chase. On the squad
probe's open paved lot three fresh companions (hammer, screwdriver, crowbar)
follow the player, and eight marked bodies in turn, at four native walk types,
are walked after the player. One turns hostile once it makes 1.1 m/s for a
second and is walking away from every companion within 7 m, the nearest 1.2 to
4 m behind it, or after 40 s. At least 6 of 8 must be walking then, at least 7
must take a companion blow within 20 s, and at least 6 within 10 s. It does not
reproduce the long trails of `-AddonNpcProbe` (with the 0.27.474 slowdown put
back it still passed 8 of 8), so read that probe's `_follow` notes for those.

`-ScenarioProbe <mode>` (0.27.475) checks API 1.4 `lf.scenarios` on the real
map. A test add-on registers on the 1.4 preview while the game loads and
defines two stories: one brings Nora Storey (close by) and Emil Storey (walks
in), one brings nobody. Since 0.27.476 the probe answers in LF's own window, with
clicks and keys handed out as `UIManager` does. The player stays where the game
put them, with god and ghost mode.
- `start` makes a brand-new world with the steps of the game's New Game screens
  (default spawn region, no seed save copied; the game mode still comes from the
  seed). `lf.scenarios.current()` must already read `waiting` at `game.ready`.
  The window must open by itself with nothing picked, pause the world for the
  15 s it stays open, take every click and key but the one for the game's menu,
  and come back paused with its pick after that menu. Screenshots:
  `lf-story-window.png` and `lf-story-window-picked.png` in the clone's
  `cache/Screenshots`. Begin then chooses the pair: `run` once, Nora
  within 9 m on the player's floor with her bat, Emil out of the player's
  sight, both joined within 180 s, one `scenario.started`, two
  `companion.recruited`, both within 8 m of the player within 150 s more, and
  no first visitor.
- `none` makes a new world and picks "On your own": nobody comes in 20 s.
- `ask` makes a new world and saves it with the window still open; `answer -SeedSave
  <the ask clone>` must still be asked, then runs the same checks as `start`.
- `chosen -SeedSave <the start or answer clone>`: the same story and the same
  two people after the reload, no window, and nothing is run, told or made again.
- `existing` uses an ordinary save: `not_offered`, no window, and choosing is refused.

`-QuestLogProbe stage|resume` checks the API 1.4 notebook in a disposable clone.
Use a quiet seed with the stock world map enabled. The switch isolates Living
Fellows and the harness from other add-ons. The harness registers its own
preview add-on before the seal.

- `stage` writes notes at the first `game.ready`, opens More and Notebook by
  clicking the real controls, and takes normal and larger-font screenshots
  with the game's Small and Large fonts. It ticks a step with the page open,
  checks the native map's center and zoom, and makes both presses of the drop
  button. It checks the owner's event, captures the three halo messages and
  saves the clone. The screenshots start with `lf-notebook-`.
- `resume` takes that retained clone as `-SeedSave`. The add-on reads the open,
  done, failed and dropped entries in its first `game.ready`. The probe waits
  for the halo cooldown and checks that loading emitted no message or drop
  event.

`-AddonToolsProbe debug|normal` (0.27.477) checks the author tools with a test
add-on: a random Strange Folk for any kitchen and a random household of two,
both from day 900, a placed Folk, a story without people, a task that takes 6 ms
and a task that fails.
- `debug` starts the game with `-debug` and opens the game's own right-click
  menu. "Living Fellows add-ons" must list all three by name with the placed one
  not spawnable (screenshot `lf-tools-menu.png`). Pat and the household must
  appear within 60 m and 60 s; in plain sight, "Remove and start over" must take
  their bodies off the map at once, with one `person.left` (`departed`) each, and
  Pat must come again with a new body. When no building near the player fits, the
  probe moves to Muldraugh, Riverside, then Rosewood. The story question must
  open its window again, and the world must save.
- `normal` runs an ordinary game: no menu entry, and every tool refuses.
- Both read the Support page (`lf-tools-support.png`) and the support report:
  the slow task named once, on its third run, and the failing task with its line
  and file, never a whole path. In debug mode the game stops in its Lua debugger
  on every error, caught or not; the probe switches that off as the game's debug
  toolstrip does.

`-StoryProbe stage` (0.27.485) plays API 1.4 scenes with real people. One companion
walks to another, a stranger appears, and the three speak in turn: the lines, the
thought, the emotes, the pace and who faces whom are measured, and nobody may move
or lose their order. Six more scenes end early: stopped by the add-on, the player
38 metres away, an order, a group order, a zombie, and the player's own Talk. A scene
asked for during a walk is refused while the walk goes on, and add-on orders are
refused during a scene (0.27.487). Only the add-on that escorts a stranger may play one
with them, and they follow again afterwards. A companion gets two memories,
keeps them through two orders and tells the newest when asked. The game is saved
during a scene. `-StoryProbe resume -SeedSave <the stage clone's save>` must find
the scene gone, both memories kept and the untold one told next.

`-TurnoffProbe whole` (0.27.489) plays The Turnoff from `addons/examples` through its
own menu rows and conversation buttons. Nora walks in, tells her story, is led off,
walks back and joins. A second add-on reaches for her in her scene and on the walk
back, and must be refused each time. The player walks off during her story, which
must carry on where it stopped. Once she has joined, a scene asked for during her
walk must be refused while the walk goes on, and a group order must end a scene once
with `order_changed`. `-TurnoffProbe stage` saves with the walk back under way and
`-TurnoffProbe resume -SeedSave <the stage clone's save>` finishes that story. `whole`
on a world saved by an older release is the upgrade check before a release.

`-NotesProbe stage` (0.27.490) gives the player a handwritten letter, a typed order and a
3000-character letter from an add-on and opens each through the inventory's own Inspect
row. The words must stay on the paper, the plain page must show the author's exact text
and the first reading is told once. A companion then arrives with a letter in the kit and
hands it over. `-NotesProbe resume -SeedSave <the stage clone's save>` must open the same
papers without telling it again, and `-NotesProbe removed` must open them without the add-on.
Screenshots are kept for the look.

`-DefinitionProbe` (0.27.484) installs `tests/api/fixtures/definition-status`,
which has one good and one bad definition of each of the 14 kinds. The rows read
in its first `game.ready` must match, with the game's own translations behind
them, and the good job and voice topic must be bound. The probe queues 300 events
right behind `game.ready`, which must still arrive. A companion then walks twice.
Stopped at once, the order must be callback, return, event. Left to arrive, it
must be return, callback, event.

`-OrderChoreProbe` (0.27.477) checks that a direct order comes before chores. A
camp resident gets four magazines and is told to move here while on the way to
the literature shelf (a general one is relabelled when the camp has none). They
must take the order at once, arrive without shelving anything on the way, and
put magazines away afterwards. The `chore_walk` and `chore_idle_walk` notes give
the time to the first 0.25 m of movement and to arrival, plus time by navigation
phase. For a comparison, run each build from the same disposable camp save
and match the starting and destination squares in the `chore_route` notes.

`-OrderChoreProbe -OrderChoreBlockedJobId auto` stages someone in the way: things
to sort lie in a dead end and the player stands in its only opening until the
worker gives up, then steps aside. The job must wait two seconds, be taken up
again within ten and finish. To watch a job of your own instead:

Use `-OrderChoreProbe -OrderChoreBlockedJobId job:<id>` with a disposable save
that has an assigned sort job and a one-square doorway on its route. Start
with a person in the doorway. Keep them there until `chore_clear_doorway`
reports a dynamic block, then have them step aside. Leave the worker alone so
the probe can time reuse and completion of the same job through the camp's
ordinary scheduler.

`-DialogueProbe` checks API 1.4 conversations on a real companion. A test
add-on registers on the 1.4 preview while the game loads and defines a
two-node conversation. A companion told to stay at the end of a straight
clear line 5 to 9 m from the player is asked to talk: LF's Talk approach must
walk them within 3.2 m before the first node opens, with its hidden choice
left out. Nine seconds later, past LF's
five-second hold, they must still be there, held by the conversation. One
choice runs the add-on's code and moves on, a close choice finishes it, and
`dialogue.closed` must say `finished` and let the companion go. Reopened, the
player steps 20 m away and it must close as `distance`.
Since 0.27.460 the probe goes through the real conversation window. It must
appear on arrival, titled with the companion's name, on the screen, with one
button per visible choice. A screenshot, `lf-dialogue-window.png`, is saved in
the run's `cache/Screenshots`. The probe clicks the window's own buttons, then
reopens the conversation twice, closing it with the title bar's X and then
with Escape. Each must remove the window at once and report `player`, and the
`distance` close must remove the window too.
Since 0.27.461 the add-on also defines a second conversation as a topic under
Check in. In LF's real Talk tab for the companion its button must show,
enabled, after the add-on's check ran for that companion
(`lf-dialogue-topic-tab.png`). With the player 20 m away it must grey within
two seconds with "Get within 16 meters to talk." (`lf-dialogue-topic-far.png`).
Back in range, a click must check again and open it. If the companion is busy
with a camp activity (often a chair by then), they must stop it and come over:
the check reports what they were doing (`was=`) and how long the walk took. Its
Leave choice must close it as `finished`. Then the add-on spawns its own stranger 3 to 6 m away.
The probe first waits up to 20 s for any meeting banter of LF's own between the
stranger and a companion to end; while it lasts the topic is greyed.
The real right-click menu (`fillWorldObjectContextMenu`) must hold the topic
in the add-on's submenu, enabled; choosing it must open the conversation with
that stranger, titled with their name (`lf-dialogue-topic-stranger.png`), and
Leave must close it as `finished`. Last, the add-on's own Folk, whose menu choice
"Ask about the Folk probe" opens a conversation, is placed 3 to 5 m away along a
clear line. Before that, a second stranger appears on the spot LF would first
pick for the Folk to talk from (`dialogue_folk_spot_taken`). In the Folk's real
right-click menu the choice must be enabled next to their plain "Wave" choice.
Choosing it must open the conversation, and the Folk must walk over within
10 s to a spot that is not the taken one (`lf-dialogue-folk.png`, titled "Folk
Tester"). While it is open the choice must be greyed. The Folk must count as
met once (on first sight, before the choice), and Leave must close it as
`finished`. If the walk fails, the console gets an `LF_DIALOGUE_FOLK_SAMPLE`
line every 2 s with the Folk's navigation search.
Since 0.27.462 the companion then gets a two-stop route: the first stop is the
square they stand on, the second a clear square 1 to 2 m away. The legs are
short on purpose. Among the probe's people, a leg of even 2 to 6 m could spend
its whole time limit in LF's route search under load and in personal-space
yields, and the walking is `-CompanionControlProbe`'s. The first stop's line
must be said as `addon.live.probe.stop` and shown overhead
(`lf-dialogue-stop-line.png`), with `move.reached` reporting `said`. The second
stop's conversation must report `opened`, open in the window once they have
walked over, and hold the route at point 2 for 6 s. After Leave, the route must
finish as `arrived` at least 2 s later (the stop's wait), with each stop
reached once. Last, the add-on's stranger from the menu step ("Menu Tester") is
escorted to a spot 3 to 5 m from them (radius 5 m) with the same conversation,
and the player is moved there. `escort.finished` must report `arrived` and
`opened`, the person must be a stranger again, and the window titled "Menu
Tester" must show (`lf-dialogue-escort.png`) and close as `finished`.

`-EncounterProbe` checks the API 1.4 encounter helpers (0.27.463). A test
add-on registers on the 1.4 preview as the game loads. It shows a thought above
the player: the game's halo timer must be running, a second thought must be
refused `think_cooldown`, and `lf-encounter-think.png` shows the text. It
wounds the player with a scratch on the left forearm and a laceration on the
right hand. Both must show in the game's body damage, the hand bleeding,
neither infected nor deep. Two more lacerations must be refused
`player_too_hurt` (three bleeding parts), and so must a scratch at 45 health;
the player is healed after. Last, the add-on spawns its own stranger 3 to 5 m
away and sends them off with `lf.people.leave`. Within 45 s LF's walk-away
route (navigation action `person_leave`) must move them at least 3 m further
from the player than they started, and they must refuse recruitment
(`lf-encounter-leave.png`); LF's route search under load can take 15 s before
the first step. Out of line of sight LF removes them after 2 s wherever they
are, so a removal after such a walk passes, and one before it fails. The player
is then moved 45 to 70 m away, and within 30 s the stranger must be removed
with `person.left` reason `addon_leave`. The probe prints one
`SC_ENCOUNTER_TRACE` line a second during the walk.

`-FolkStatusProbe` checks API 1.4 Folk starts and `lf.folk.get` (0.27.464). A
test add-on registers on the 1.4 preview as the game loads and defines the Folk
"Rook Tester" with background `carpenter`, skills Carpentry (perk ID
`Woodwork`) 2 and First Aid (`Doctor`) 3 (a carpenter starts at 4 and 0, so
both differ and Woodwork must be set lower), and trust 37 and bond 14. Before
it appears, `lf.folk.get` must read `waiting`, and an unknown name
`folk_not_found`. The probe places the Folk 3 to 5 m from the player on a
straight clear line, the way LF places a roadside Folk. The real body must
carry the carpenter profession, exactly those two perk levels, and that trust
and bond, and `lf.folk.get` must read `active` with the body's ID as `person`.
Within 30 s LF's own meeting must mark them met (`folk.met`,
`lf-folk-status-met.png`). They are then recruited through LF's trial (forced,
so its conditions don't apply): during the trial they read `active`, after
joining `recruited` with the companion's ID (`folk.recruited` names the same
ID); the companion keeps the perk levels, and trust is at least 37. Last, the
player dismisses them, and they must read `left` with the same companion ID.

`-ApiBenchProbe` runs the API test bench (`tests\addons\api-test-bench`,
0.27.465) in the real game. The run copies the bench into the sandbox mods as
`LFApiTestBench` and loads it after Living Fellows and before the harness, so
it opens the 1.4 preview first. The probe empties the clone's overloaded
player to worn clothes, bags too (the seed saves were played with an unlimited
weight mod; the comb exchange needs room, the heavy load drains health, and a
dropped pile would give the camp minutes of floor sorting), steps 6 m outside the camp
when the player starts inside it (inside, stay is camp duty and idle behaviors
wait behind camp work), ticks all four opt-in tests (the fourth protects a
building 14 to 40 m away and releases it) and presses Run all. It plays the player's part as the bench asks: it steps 8 m
out of the watched circle and back, picks lines with the conversation window's
own buttons, picks the bench topic under Check in on the companion's Talk tab
and on the stranger's right-click menu (from 2 to 3 m away on a clear line),
and clicks "Bench
check" and "Bench: hold here" on the companion's real right-click menu. For
the idle behavior it issues `set_scavenge` off, the command the panel's
Scavenge when safe tick sends, since an add-on behavior scores just below the
companion's own looting and shelving. It waits up to six
more minutes for the sandbox camp's residents to take the bench job and
activity, then presses Finish. Every row must pass. The only rows allowed to
skip are a planned 1.4 step, the preview row, and these sandbox cases: the
first save round trip, no camp, and reanimation turned off. The run's events
must include each one the bench produces. Each row prints as
`SC_API_BENCH|row|STATUS|id|detail`, each kept event as `SC_API_BENCH|event|`,
and once a second, when it changes, the bench companion's order, activity,
action owner and where its comb is as `SC_API_BENCH|trace|`. Give the run
`-TimeoutSeconds 2700`: the camp part alone can take fifteen minutes, and the
harness default (300 s) stops it halfway.

Grid control uses `-GridControlProbe -EngineSound -LivingFellowsOnly -NoSteam
-IsolatedSourceBridge`. `-EngineSound` enables the real AmbientStreamManager
while muting only the copied options. It surveys all seven sites, mounts actual
radio/battery items, checks outdoor generator supply, permanent controller
ownership, event-driven cracking and native power transitions. Add
`-GridControlStage` to retain an energized save, then run with
`-GridControlResume -SeedSave <retained clone>` to verify lease and heat recovery
and the native blackout. Setup and work timestamps are shortened in the cloned
fixture; production contains no acceptance-test seams.

For wood driving diagnostics, the probe uses the saved crew, car, real trees
and permitted storage. Its log records elapsed time, staged waypoints, squad
holds, path-search age, recovery attempts and crew health. Action history is
read without advancing the action supervisor. Crew death fails the run immediately.

```powershell
.\scripts\Invoke-LiveSandboxTests.ps1 -WoodExpeditionProbe -WoodExpeditionTravelMode drive `
    -WoodExpeditionCrewSize 3 -LivingFellowsOnly -NoSteam -IsolatedSourceBridge `
    -WoodExpeditionDeadlineSeconds 1500 -TimeoutSeconds 1650
```

The default wood observation deadline is 780 seconds. Extending it changes
the test's observation budget, while the expedition retains its ordinary
return timer. Optional `-WoodExpeditionStockEquipment` and
`-WoodExpeditionQuietSite` are explicit clone fixtures: missing equipment may
be stocked, and zombies within 60 tiles of forest work may be removed. Neither
flag clears the return road. Additions and removals are recorded in the results.

`-ReliabilityPass` adds an explicit cloned parking fixture to the wood probe.
It draws a fitting outline around the stopped saved car without moving it.
A real parked car obstructs the nearest road connector. The probe verifies
either a clear mapped alternative or a correct refusal with the saved car
stationary and its engine off. In the refusal case, it removes only its own
blocker and verifies normal access again; this is not reported as a detour.
The saved vehicles remain untouched. The reliability flag also requires the
normal player kitchen walk and south-wall check after solo restoration. Tree cutting,
packing, driving, return and delivery continue through production code.

With `-FirestationRestProbe -ReliabilityPass`, the same switch reuses the
existing bounded Rosewood firestation survey for a performance comparison.
It replaces only the clone's camp records, marks native containers on both
floors and stocks small test supplies. It creates four ordinary recruited
workers, reusing surviving fixture workers when resuming a retained clone.
Saved fixture identities must finish restoring first; clones with excess test
workers are rejected. Use a clean seed for the final comparison. A native
outdoor generator and ordinary light switches power the building, and the
observer starts in its largest retained ground-floor room.
Normal decisions remain scheduled; saved distant companions are also retained.
Four 45-second samples cover closed menus, Base, EMMA and closed menus again;
the first eight seconds of each phase warm up. Reports include render gaps,
AI timings and building-discovery calls. The cloned computer is powered and
unlocked explicitly for this measurement. Screenshots and raw reports stay
in the isolated run. Neither mode belongs to the routine five-check gate.

This is a private in-game integration harness for the real Project Zomboid
42.23.0 Stable single-player client. It is deliberately outside `LivingFellows`
and is not copied into Workshop staging or release archives.

The runner creates a unique directory under `build/live-sandbox-runs`, clones a
seed save into that directory, copies the current source mod and harness mod,
and starts Project Zomboid with `-cachedir` pointed at the clone. The original
save, real `latestSave.ini`, real mod list, logs, and user database are never
opened by the test client. Local/Vortex mod payloads are made visible through
junctions inside the retained run; the runner does not automatically delete a
tree that contains junctions.

The test mod automatically continues the cloned save and runs a bounded state
machine against real engine objects. The smoke suite verifies:

- exact single-player and native-bridge readiness;
- deferred `SCNativeCompanion extends IsoPlayer` construction;
- registry/native ownership and local-player slot isolation;
- bounded route evaluation on loaded `IsoGridSquare` objects;
- generation of alternative follow paths when the loaded geometry permits it;
- observable follow progress through the production decision loop;
- threshold pause plus left/right room sweep when a loaded room is nearby;
- native rear-facing and formation-facing restoration;
- unchanged player-0 singleton and coordinates throughout companion actions.

To verify sorting-floor pickup and a visible trash pile with real native items,
use a cloned save that has a recruited companion and marked Tools, Medical,
Construction, or Food storage with room:

```powershell
.\scripts\Invoke-LiveSandboxTests.ps1 -FloorSortProbe -LivingFellowsOnly `
    -NoSteam -TimeoutSeconds 300
```

Run the static contract first:

```powershell
.\tests\live\run_live_harness_static.ps1
```

Then close Project Zomboid and run the real client test. With no arguments it
uses the save named by the real `latestSave.ini`, but only as read-only input:

```powershell
.\scripts\Invoke-LiveSandboxTests.ps1
```

If a direct executable launch reports `SteamAPI_Init() failed` while the
desktop Steam shortcut works, add `-SteamLaunch`. This sends the same isolated
`-cachedir` and test arguments through Steam app 108600. The runner waits for a
new Project Zomboid process tied to the cloned cache before it controls or
stops that process; it never treats the Steam process as the game. Steam and the
harness must run in the same Windows user context. This option does not change
the user's persistent Steam launch options.

When the installed native bridge differs from this checkout, use
`-IsolatedSourceBridge` with the direct Java launch. The disposable process
loads the checkout's bridge JAR from its cloned payload. The installed bridge
and `ProjectZomboid64.json` are left untouched; this option cannot be combined
with `-SteamLaunch` or `-ExternalUiControl`.

```powershell
.\scripts\Invoke-LiveSandboxTests.ps1 -SteamLaunch
```

For the release-isolation run, add `-LivingFellowsOnly`. The cloned world is
still used as read-only input, but only Living Fellows and the private harness
are placed in its isolated mod list; no local/Vortex mod junctions are created:

```powershell
.\scripts\Invoke-LiveSandboxTests.ps1 -LivingFellowsOnly
```

To verify the faction overlay visually, provide a PNG destination. The runner
waits for a discovered test faction, focuses the real client, presses `M`, waits
for the in-game world-map draw assertion, captures the client area, then presses
`M` again so the remaining live assertions can finish:

```powershell
.\scripts\Invoke-LiveSandboxTests.ps1 -LivingFellowsOnly `
    -FactionMapScreenshot .\build\faction-map.png
```

Add `-FactionMapOnly` for a fast visual check that skips unrelated movement and
combat probes. If the cloned save is already at its faction cap, this mode uses
an existing living faction as the disposable map fixture.

When a seed needs its map mods but an unrelated gameplay mod interferes with a
focused diagnostic, exclude only that mod from the disposable clone:

```powershell
.\scripts\Invoke-LiveSandboxTests.ps1 -ExcludeModId ExampleModId
```

Use `-PrepareOnly` to inspect the clone without launching the game. Every run is
retained with a manifest, isolated console, event log, and terminal summary.
`PASS` means every applicable assertion passed; environment-dependent geometry
may produce an explicit `SKIP`, never a false pass.

The upstairs haul probe follows one Gravekeeper through a body collection that
starts on an upper floor. It surveys every upper window over the camp, puts a
body in one upstairs room and opens a window over open ground in the next
room, then checks that the body is dragged through to that window, thrown,
lands on the ground floor, and is picked up again and burned on a pyre. When
the cloned camp has no upper floor, the probe marks the nearest loaded
two-story house with a usable layout as camp ground and lets the camp's stair
survey link its upper floor. Other bodies in the camp are marked as burned in
the clone so only the probe's body is collected:

```powershell
.\scripts\Invoke-LiveSandboxTests.ps1 -UpstairsHaulProbe -LivingFellowsOnly -TimeoutSeconds 900
```

`UPSTAIRS_WINDOW` lines in the console list every upper window with what lies
outside it; a failure reports the hauler's navigation and animation state.

The office haul probe uses the loaded camp's actual rooms and doors, preferring
Jill and the room named `office`. It reuses or creates a native empty grave in
the marked burial plot, stages one real corpse and the worker on verified clear
floor, then runs collection through the normal production controller. A pass
requires three distinct real door crossings while dragging, no window throw,
and the corpse released inside the burial plot within three minutes. It leaves
other residents and the house's walls, furniture and doors in place. Jill's
normal Decision scheduler, spatial batching, movement renewal and base-job
lease run the job. Her other collection orders are paused in the clone and the
actual fixture job receives priority 5. Staging issues the normal Base duty
command and cancels the old retained work before placement. Selected unprotected
surplus may be stowed in existing camp containers so routine unloading cannot
replace the test job. Exact item identities and original containers are recorded
and restored afterward; equipment, personal items and essential supplies remain
carried. Temporary command, order/job states, body
exclusions and the decision observer are restored when the probe finishes.
Survey-only does not stage a hauling job.

```powershell
.\scripts\Invoke-LiveSandboxTests.ps1 -OfficeHaulProbe -LivingFellowsOnly -TimeoutSeconds 420
.\scripts\Invoke-LiveSandboxTests.ps1 -OfficeHaulProbe -OfficeHaulSurveyOnly -LivingFellowsOnly
```

`OFFICE_ROOM`, `OFFICE_DOOR`, `OFFICE_ZONE` and `OFFICE_HAUL_TRACE` record native
geometry, door crossings, search age, expansions and active slice budget,
Decision ownership, sensing completeness and the grappled body's position.
Native screenshots remain in the run's cache.
`-OfficeHaulBaseline` restores committed production/navigation/traversal Lua in
the disposable payload for comparison; the checkout and installed game remain
unchanged.

The field cargo probe tests unloading into the installed '93 Ford F-350 Dually.
The runner copies that mod and its DAMN Library dependency into the disposable
cache, including when `-LivingFellowsOnly` is used. It does not download, install
or change the user's mods. The probe stages real produce and seeds in a nested
bag to represent a saved post-harvest delivery, checks the real cargo part and
native worker capacity, and verifies exact item ownership after unloading.

```powershell
.\scripts\Invoke-LiveSandboxTests.ps1 -FieldCargoProbe -LivingFellowsOnly -NoSteam -IsolatedSourceBridge -TimeoutSeconds 420
```

The guard-to-Follow probe uses one existing recruited camp resident and existing
native furniture in a disposable save clone. It issues ordinary Follow during
an actual guard path search, then stages a guarded seated break through public
`Downtime.update(..., "sit")` while ordinary Decision remains scheduled. The
second Follow must clear the old route and activity token, leave duty, stand up,
and physically move toward the observer. No companion is relocated or forced
into a pose. Only the observer moves to a clear loaded tile 9–15 tiles away.
Original command/resident state and observer position are restored afterward;
protected and equipped gear retains its exact owning actor. A missing chair or
unachievable native seated break is a fixture failure, not a passing handoff.
`GUARD_FOLLOW_TRACE` and before/after native screenshots record both cases.

```powershell
.\scripts\Invoke-LiveSandboxTests.ps1 -GuardFollowProbe -LivingFellowsOnly -NoSteam -IsolatedSourceBridge -TimeoutSeconds 600
.\scripts\Invoke-LiveSandboxTests.ps1 -BarricadeProbe -LivingFellowsOnly -NoSteam -IsolatedSourceBridge -TimeoutSeconds 600
.\scripts\Invoke-LiveSandboxTests.ps1 -BarricadeProbe -BarricadeHardening -LivingFellowsOnly -NoSteam -IsolatedSourceBridge -HiddenWindow -TimeoutSeconds 1800
.\scripts\Invoke-LiveSandboxTests.ps1 -BarricadeProbe -BarricadeHardening -BarricadeMatrixOnly -LivingFellowsOnly -NoSteam -IsolatedSourceBridge -HiddenWindow -TimeoutSeconds 1200
```

`-BarricadeHardening` also cancels an active native plank action, checks exact
inventory retention and that no late plank appears, removes and recreates the
maintenance mark, then resumes the normal four-plank job. It first discovers a
loaded west-facing window and door with two usable sides, using the same camp
reach rules as production. The door is closed for planning, then reopened before
the worker arrives. It then tests same/opposite
plans, a one-shot plank and removal. Missing fixtures fail the run. These extra
cases start with real materials placed in the worker's inventory or existing
bag; the main scenario tests shelf fetching. They never modify the source save.
`-BarricadeMatrixOnly` reruns those side/action cases without repeating the main
cancellation and supply-fetching scenario.
The extended main scenario has a 12-minute budget for cancellation, rescheduling
and automatic retries; the production worker timeout remains 90 seconds.

To verify the camp alarm, the probe puts one new resident to sleep in a real
camp bed beside an outside wall, stands a second in the yard just outside that
wall and a third about eight tiles off, sends the save's own residents out of
earshot, and lets a zombie into the camp in front of the one in the yard. With
the ordinary decision loop running, the sighting must raise a stand-to, the
shout must wake the sleeper through the wall, the third must come to the one
who saw it, and the alarm must clear once the zombie is gone:

```powershell
.\scripts\Invoke-LiveSandboxTests.ps1 -BaseAlertProbe -LivingFellowsOnly -TimeoutSeconds 600
```

`ALERT_TRACE` lines give each second's alert level and each fixture
resident's position, decision and alarm directive.

To measure squad survival against native zombies in a disposable cloned save,
run three trials each of 3 companions versus 6 zombies, 5 versus 10, and
5 versus 12. Every companion receives a crowbar and a Stay order. Zombies
spawn around the squad and target its members. The result file records living
companions, zombie kills, and offensive actions after 55 real seconds per
trial. A passing harness validates that combat occurred and measurements were
written; it does not imply a target survival rate.

```powershell
.\scripts\Invoke-LiveSandboxTests.ps1 -SquadCombatProbe -SquadCombatTrials 3 `
    -SquadCombatSeconds 55 -LivingFellowsOnly -NoSteam -TimeoutSeconds 900
```

Read `cache/Lua/LivingFellowsHarness/squad-combat-results.txt` in the
retained run directory for individual trial results. After each trial the
console has a `SC_COMBAT_PAIR_BLOCK` line (0.27.474): how often and how long two
companions stood in each other's blow at one zombie with neither striking.
Each companion counts its own spell, so a pair gives two. `cycled` spells
cleared and formed again without a blow, `longest_attacked_ms` is how long the
zombie was attacking that companion meanwhile.

The focused Arthur and Spiffo Pack probes each use a separate cloned-save run.
They scan a loaded 81 by 81 area for an eligible real bedroom or living room,
then create the authored encounter there. Arthur's probe waits for the native
bed pose, checks his bedside menu and dialogue, leaves him alone, then returns
to verify a native corpse on the bedroom floor. The Pack probe checks all
four native costumes and empty hands, then enters the den and checks the spoken
invitation, hostile reveal, and four equipped shivs. A seed near suitable
houses can use its current location; use `-OddballSiteX` and `-OddballSiteY`
together to search around another loaded map point. The screenshot option
captures the bed scene or the four costumes before the Pack reveal:

```powershell
.\scripts\Invoke-LiveSandboxTests.ps1 -LivingFellowsOnly -OddballArthurProbe `
    -OddballSceneScreenshot .\build\arthur-live.png
.\scripts\Invoke-LiveSandboxTests.ps1 -LivingFellowsOnly -OddballPackProbe `
    -OddballSceneScreenshot .\build\spiffo-pack-live.png
```

The Strange Folk batch probe tests one of the seven folk added together per
cloned-save run. It finds a real site near the observer, or near
`-OddballSiteX`/`-OddballSiteY`, and keeps the ordinary decision loop and
faction pulse running. The probe only plays the player's part: walking up,
choosing menu lines, working a radio through the real context menu, and
finishing off walkers. Only the ambient stranger spawner is paused.

- `firecracker`: ten tagged firecrackers, native throws that leave real traps,
  her refusal to stop, flight from a walker, and running off once unseen.
- `bitten`: the native bite and notebook, sitting on the floor, his greeting
  and menu, infection progress on the engine clock, mercy, and a body that
  stays down for two minutes.
- `dads`: kit in hand, setup/punchline beats, three verdicts, and the beer and
  standings page.
- `preacher`: the radio van and its range, a sermon heard on a real radio
  tuned to 103.4, the in-person greeting, and handing over a book.
- `gunshop`: Bob's shotgun and stock, the real window smash with five spawned
  walkers, his fight, counted kills, and the reward.
- `soldier`: the kit, calls made from the real radio context menu, replies and
  a sitrep heard on 146.6, trust by day, the cache address, the meeting, and
  radio discipline.
- `hitchhiker`: boarding the player's stopped car into a real seat, her
  address, and the arrival. The drive itself is the player's, so the probe
  moves her destination to a house beside the car, a bedroom house when one
  is near. It then checks that she unlocks her door and walks in, vanishes,
  the house is cleared and shut behind her, and the aged body in her clothes
  with the letter is found.

```powershell
.\scripts\Invoke-LiveSandboxTests.ps1 -StrangeFolkBatchProbe -StrangeFolkBatchTarget gunshop `
    -OddballSiteX 12093 -OddballSiteY 6787 -LivingFellowsOnly -NoSteam `
    -IsolatedSourceBridge -HiddenWindow -TimeoutSeconds 600
```

`SC_REAL_SANDBOX|FOLK|SAY` and `|RADIO` lines record every line spoken and
every radio line heard. Per-folk trace lines record stage, distance and sight.

Two variants are diagnostics rather than folk. `bittenkill` kills Hershel
outright instead of granting mercy, so only his death hook keeps the body
down. `throwlab` has the player and Bernice throw the same native firecracker
across open ground and around walls, logging every landing square.

For a targeted Arthur bed pose diagnostic, pair `-OddballBedX` and
`-OddballBedY` with `-OddballPoseOnly`. The probe records native on-bed flags,
physical bed occupancy, entry geometry, and the fallback reason, then captures
the scene and stops before the bedside story.

The runner copies Build 42's `reset-mods-42_00.txt` marker before writing the
isolated mod list. Without that marker the first boot of a fresh cachedir clears
`default.txt`, which would leave the harness waiting harmlessly at the main menu.

Build 42 also pauses at a mouse-only click-to-start gate after an existing world
has loaded. The runner waits for the engine's completed-load marker and posts a
left click to the exact game window it started. GLFW requires real mouse state,
so the cursor is placed briefly and restored immediately; retries stop as soon
as the harness writes its first live assertion.

## Native profile storage

Use an isolated standalone payload and cache under `D:/LF/runs`. Place
`pzo_startup/ModStorageCompatibility.lua` in the disposable Living Fellows
`42/media/lua/client` folder. The probe must run with Living Fellows as its
mod owner. Prefix the disposable copy with `local mode = "stable-seed"` and
start the ordinary standalone launcher to the main menu. Every phase reports
`LF_PROFILE_RESULT` in stdout and exits the game.

1. Start with an isolated fixture containing legacy preset, panel layout and
   guidance files in `Lua`. The historical `stable-seed` and `stable-cold`
   modes produce those files on 42.22.2 with a compatible older checkout.
2. Point the exact 42.23 candidate launcher at that cache. Run `upgrade`, then
   restart with `scoped-cold`. Check that the legacy files retain their hashes
   and scoped storage contains the updated generation.
3. Run `isolated` in a different empty cache. It should start with the default
   panel, no named preset and no guidance progress.

Replace the injected mode line before each launch. This probe changes only
the disposable profile. Keep its Lua file out of the public payload.

## Companion driving probe

`-DrivingProbe -PickupLifecycleProbe` exercises pickup view ownership, exact
handset request/reply, two native passenger cycles, and cold camp query/cancel.
It isolates wheel mechanics from ordinary decisions. `-DrivingProbe
-PickupServiceProbe` keeps normal companion AI scheduled and runs the production
pickup controller from camp dispatch through native passenger boarding, a ride,
normal exits, empty return, parking and durable camp completion. It includes
nearby eligible followers and uses acknowledged Retry for a bounded turn refusal.
The probe captures the review sheet, remote drive and primary-view handoff.
Add `-PickupWatchProbe` to borrow a real indoor Base Watch resident and restore
that same resident and saved native slot after the return. Add
`-PickupColdServiceProbe` for a complete ordinary journey followed by a separate
cold-loading fixture: stage only the caller at a distant road, restore and cancel
the actual primary-only dormant driver and unloaded car, then restore them again,
make an acknowledged second call and verify native departure with the same key.
The lifecycle probe also exercises all four handset/computer endpoint pairs with
real mounted radios and a camp relay after the driver's handset is unequipped.

`-PickupSavePhase acquire|board_driver|outbound|waiting_board|ride|returning|finish`
saves and closes the cloned game at that controller phase. Moving phases wait
for actual native motion. Use the emitted retained save as `-SeedSave` with
`-PickupResume` to restart the real game and finish the same job, with the same
survivor, car, key and reserved party seats. Save and resume are separate runs.
Both modes require an isolated cloned save and the matching source bridge; all
driver/car movement after fixture setup is normal navigation or native physics.

The Markus passenger proof uses the same isolated driving fixture with the
real player in native seat 1. It verifies that ordinary driving still refuses
the passenger, the service-only bridge entry drives a short straight leg with
player slot 0 unchanged, and both occupants can exit after stopping. It also
claims a native taxi, checks its real part containers, settles the first free
ride, and pays the second fare with an exact loose jewelry item:

```powershell
.\scripts\Invoke-LiveSandboxTests.ps1 -DrivingProbe -TaxiPassengerProbe `
    -LivingFellowsOnly -NoSteam -TimeoutSeconds 300
```

The runner prints a retained **Taxi recovery seed** path. Reload that clone in
a new game process to verify the same native vehicle SQL ID and paid item ID:

```powershell
.\scripts\Invoke-LiveSandboxTests.ps1 -DrivingProbe -TaxiRecoveryResume `
    -SeedSave '<Taxi recovery seed path>' `
    -LivingFellowsOnly -NoSteam -TimeoutSeconds 300
```

This proves the fare and cab recovery layer. Public radio dispatch, pickup,
route service and vehicle retirement remain behind the booking gate.

`-DrivingProbe` checks real car mechanics with a companion at the wheel. It looks
for a straight Nav-zone road within about 66 tiles of the observer, moves the
observer to the roadside, spawns a `Base.CarNormal`, and spawns a companion at
the driver's door. The companion boards seat 0 through `SC.Vehicle.boardDriver`,
holds the car's key, and drives through `SC.Driving`. The probe checks that the
engine starts, which way positive steering turns the car, a 10 km/h cruise with
heading hold, stopping on request, the lane scan seeing a parked car placed
16 tiles ahead, braking by itself for that car without touching it, a real crash
into a parked car 20 tiles on at 20 km/h with obstacle braking switched off (the
car must take vanilla crash damage), and letting go and getting out.
`SC_REAL_SANDBOX|DRIVE` lines trace speed, pedals, steering, engine state and the
lane scan every 250 ms. Add `-DrivingScreenshotDirectory` to capture
`driving-cruise.png` at cruising speed and `driving-crash.png` after the crash.

```powershell
.\scripts\Invoke-LiveSandboxTests.ps1 -DrivingProbe -LivingFellowsOnly -TimeoutSeconds 600 `
    -DrivingScreenshotDirectory .\build\driving-shots
```

`-DrivingProbe -DrivingCalibrationProbe` records intersection Phase 0 on the
unchanged driving implementation. Use `-LivingFellowsOnly -NoSteam
-IsolatedSourceBridge -EngineSound -HiddenWindow -TimeoutSeconds 3600` and an
explicit `-SeedSave`. It constructs a native asphalt pad in the checked open
field near 6444,5461, then measures `CarNormal`, `Van` and `PickUpTruck`. Each
car has twelve cases: cruise targets 6/12/20 km/h, each with inputs
`+1,-1,+0.5,-0.5`. Every case provisions a fresh, full-condition car and key
before measuring, boards a real companion through the ordinary vehicle API,
then records the native wheel angle, controller angle, speed, position, tyre
skid and surface about every 50 ms. No repairs or pose/velocity writes occur
during measurement. Zombie contact, body damage or leaving the pad rejects a
circle. Ordinary native tyre/suspension wear is recorded separately, together
with tyre condition, pressure and friction; it is never repaired mid-trial.
Once a circle is complete, two additional two-second steering steps record
wheel easing at cruising speed, under the separate `response` mode.
Debug mode is used for read-only access to unexposed native telemetry.

After the circles it records the existing driver on four real planner routes:
four-way, T, angled and a crossing followed by a curve. Baseline contact,
damage and blockage remain in the evidence; recorder PASS is not clean-turn
acceptance. `-DrivingCalibrationCases '1,13,25'` repeats a subset and the roads;
`-DrivingCalibrationCases baseline` records just the roads.
Use `-DrivingCalibrationBaseline curve_crossing` to repeat one road fixture.
The roadside observer is centred over the route's complete bounds, keeping
the native physics window loaded through the curve and final approach.
Files are `phase0-tracks-csv.txt` and `phase0-{geometry,routes,trials,parts}-tsv.txt` under the
clone's `Lua/LivingFellowsHarness`. These suffixes respect the game's file
extension allowlist. Keep measured cruise targets distinct from actual speeds
and fit steady tracks separately from wheel easing. The probe changes no
production driving code and never controls zombie navigation.

Analyze the retained files with `python tests/live/analyze_intersection_phase0.py
<clone-Lua/LivingFellowsHarness> --out <analysis-directory>` (NumPy and
SciPy required). The output separates measured body-origin and rear-axle radii,
the initial wheel response, fitted coefficients and opposite-direction checks.
The empirical model is limited to the measured asphalt, roadworthy-car domain;
it does not establish acceptance for new corner behavior.

`-DrivingProbe -ConvoyProbe` checks a recruited companion assigned to a second
car. The disposable save seats the real player in a lead car, applies native
accelerator and brake inputs through a harness-only bridge helper, and verifies
that the companion starts its engine, follows under native vehicle physics
within a nine-metre body gap for two seconds, then parks about two metres
behind the lead car before exiting. The test measures native hulls, rather
than centre distance. Before the clear parking attempt it releases and restarts
the companion's wheel owner on the real seated actors, then exits the player
in the same Lua call, before another convoy pulse can record the lead. The first
parking request receives one test-only refusal; the next request must recover
through the real native bridge after production Hold. The cars then park and
exit under normal physics. Rolling-target arrival is covered by the native and
Lua regression harnesses rather than this live scene.
The probe repeats with the first parked car obstructing a
second lead and requires a stopped timeout exit after 7--22 seconds.
The helper is not part of the shipped bridge:
the runner compiles `auto_start/SCConvoyHarness.java` into the disposable
launch agent and sets `SC_LIVE_CONVOY_HARNESS=1` for that game process, and
the bridge exposes it to Lua only when both are present. The convoy probe
therefore needs the isolated Java launch (no `-SteamLaunch` or
`-ExternalUiControl`). Use `-IsolatedSourceBridge` to test the candidate bridge
without changing the game installation. The real player's car is steered on
the verified street with normal accelerator, brake and steering inputs; it
waits for the companion's engine before setting off. Screenshots capture both
parking cases before and after. `SC_CONVOY_FOLLOW` and `SC_CONVOY_PARK` record
the hull gap, lateral offset, speed and exit timing.

```powershell
.\scripts\Invoke-LiveSandboxTests.ps1 -DrivingProbe -ConvoyProbe `
    -LivingFellowsOnly -NoSteam -IsolatedSourceBridge -EngineSound `
    -HiddenWindow -TimeoutSeconds 600
```

Add `-DrivingRoute` to drive a route instead. The probe asks the expedition road
planner for a route 70 tiles down the same road and parks a car in the
companion's lane 18 tiles on, with two still zombies 36 and 40 tiles on. The
companion follows the route, slides round the parked car without touching it,
runs the zombies down (a companion's car kills zombies it touches), and stops at
the end. It then turns round with a three-point turn and drives the route back
round two parked cars waiting in its new lane. Screenshots, when asked for, are
`driving-swerve.png`, `driving-turn.png` and `driving-return.png`.

```powershell
.\scripts\Invoke-LiveSandboxTests.ps1 -DrivingProbe -DrivingRoute -LivingFellowsOnly `
    -TimeoutSeconds 900 -DrivingScreenshotDirectory .\build\route-shots
```

Add `-DrivingTurn` instead to drive street to street. The probe finds a side
street that meets the test road, starts the car 28 tiles before the junction,
and asks the planner for a route 26 tiles up the side street. It checks that the
route turns at least 60 degrees and that the car takes the corner, arrives
within 4 tiles of the route end, and keeps to the right-hand lane of the new
street. The screenshot, when asked for, is `driving-corner.png`.

Combine `-DrivingTurn` with `-TaxiCallProbe` to book Markus from the far verge
of that same real junction. The public taxi service owns the pickup and ride;
the turn fixture only selects the junction and initial observer position.

```powershell
.\scripts\Invoke-LiveSandboxTests.ps1 -DrivingProbe -TaxiCallProbe -DrivingTurn `
    -LivingFellowsOnly -NoSteam -IsolatedSourceBridge -TimeoutSeconds 600
```

WP5 verifies normal companion AI without unregistering Decision. The route
holds at the outbound wreck for 2.5 real seconds, then checks seat zero again
through the turn and after arrival. Decision must continue ticking throughout.
Ambient foot threats must not pull a healthy driver from the wheel, including
zombie pressure, player danger, and nearby hostile humans. Medical emergencies,
urgent needs, an explicit retreat order, a faction emergency, or a native grab
still preempt the drive.

```powershell
.\scripts\Invoke-LiveSandboxTests.ps1 -DrivingProbe -DrivingRoute -DrivingWithAi `
    -LivingFellowsOnly -ExternalUiControl -TimeoutSeconds 900
```

The negative control disables only the cached copy of Decision's driving gate.
It must fail at the stopped-driver seat check and exit nonzero; a PASS would
show that the positive probe did not actually depend on the gate.

```powershell
.\scripts\Invoke-LiveSandboxTests.ps1 -DrivingProbe -DrivingRoute -DrivingWithAi `
    -DrivingGateNegativeControl -LivingFellowsOnly -ExternalUiControl `
    -TimeoutSeconds 900
```

The full-road block mode first asks for an alternate route and samples every
segment in the loaded world. If no loaded alternate exists, it reports
`LIVE_SANDBOX_SKIP`, never `LIVE_SANDBOX_PASS`. If one exists, parked cars span
the road; the production drive job must block, replan around an avoidance
circle, arrive without contact, and stay in the driver's seat.

```powershell
.\scripts\Invoke-LiveSandboxTests.ps1 -DrivingProbe -DrivingBlocked `
    -LivingFellowsOnly -ExternalUiControl -TimeoutSeconds 900
```

The save test uses two successive disposable clones. Stage saves while the
companion is moving in seat zero with the exact key verified in its inventory
or the car's ignition. The observer stands on a clear roadside tile within
12 tiles of the moving car so the car loads again with the save. Stage then
waits for the game's normal save and exit. Its
output prints the **Driving resume seed** path. Use that
exact retained clone as the second run's `-SeedSave`; Resume creates another
clone and checks the saved seat record, driver-door placement, key, parked car,
and absence of an automatic drive after five seconds.

```powershell
.\scripts\Invoke-LiveSandboxTests.ps1 -DrivingProbe -DrivingSaveStage `
    -LivingFellowsOnly -ExternalUiControl -TimeoutSeconds 600
.\scripts\Invoke-LiveSandboxTests.ps1 -DrivingProbe -DrivingSaveResume `
    -SeedSave 'PATH PRINTED AS DRIVING RESUME SEED' `
    -LivingFellowsOnly -ExternalUiControl -TimeoutSeconds 600
```

The run needs the branch's bridge on the game's classpath, so install it first
with `.\scripts\Install-NativeBridge.ps1`. Before replacing the installed
bridge, preserve both its JAR and the installer script from that same version.
After all clones exit, run the saved installer with
`-PrebuiltBridgeJar <saved-jar>` to restore the original installation. The
current branch's installer checks its own protocol and rejects an older JAR;
it cannot restore a bridge from an earlier version. The click-to-start helper
targets only the client process it
started, waits for the world-load log, and stops clicking once live results
begin; the in-game harness separately checks that game time runs.
With `-ExternalUiControl`, the runner never sends a click or key to the game
window and never captures its pixels. A separate UI controller must click the
Build 42 start gate after the runner prints the world-load message.

## Expedition car probe

`-DrivingProbe -TeamDriveProbe` uses a disposable save clone to mark a parking
area, select its car, board a three-person squad into native seats, drive to a
site, leave the car, return, park within the marked area, and get everyone out.
The car uses a real key and measured fuel. `-DrivingRemote` first checks physical
driving beyond player 0's loaded area. These probes need the matching branch
bridge; preserve and restore the installed bridge as described above.

```powershell
.\scripts\Invoke-LiveSandboxTests.ps1 -DrivingProbe -TeamDriveProbe `
    -LivingFellowsOnly -ExternalUiControl -NoSteam -TimeoutSeconds 900
```


The restart probe takes two runs. Stage saves a cloned world mid-drive and
prints its retained save path. Resume clones that stage save, verifies the
restored car and team, then checks automatic fresh boarding and the return to
the marked parking area. Pass the exact stage path to `-SeedSave`; the runner
also requires its stage proof file. Never use an active playtest save as seed.

```powershell
.\scripts\Invoke-LiveSandboxTests.ps1 -DrivingProbe -TeamDriveProbe `
    -TeamDriveRestartStage -LivingFellowsOnly -ExternalUiControl -NoSteam `
    -TimeoutSeconds 900
.\scripts\Invoke-LiveSandboxTests.ps1 -DrivingProbe -TeamDriveProbe `
    -TeamDriveRestartResume -SeedSave 'PATH PRINTED BY STAGE' `
    -LivingFellowsOnly -ExternalUiControl -NoSteam -TimeoutSeconds 900
```

For an ordinary camp profile with both LF windows explicitly closed:

```powershell
.\scripts\Invoke-LiveSandboxTests.ps1 -ObserveSeconds 120 -ObserveMenusClosed `
    -LivingFellowsOnly -NoSteam -IsolatedSourceBridge -HiddenWindow
```

This observes the saved crew without assigning new orders. It verifies that the
companion panel and terminal stay closed and prints the built-in performance
report at completion. Computer-service timing is included even when it is below
the top twelve systems. Compare equivalent cloned saves without running the
project gate alongside a timing sample.

## Rosewood bed exits

`-FirestationRestProbe` walks real companions through the station's doors and
stairs, sleeps in both upstairs bedrooms, then tests a sleeping bag, bunk and
couch. Every individual trial must get up, clear the mattress with the whole
collision body, and walk to a different floor tile before removal.
`-FirestationRestGroup` adds three simultaneous sleepers in each bedroom.
`-FirestationRestFirstTrial 2` can start the grouped check in the smaller room.
The `FIRESTATION_EXIT` lines record position, original bed, native pose, owner,
available clear exits and the production exit result. A failed exit also saves
an engine screenshot. These are geometry and movement checks, not performance
samples; the full project gate may run alongside them.

```powershell
.\scripts\Invoke-LiveSandboxTests.ps1 -FirestationRestProbe -FirestationRestGroup `
    -LivingFellowsOnly -NoSteam -IsolatedSourceBridge -EngineSound `
    -HiddenWindow -TimeoutSeconds 900
```

## Follow after vehicle exit

`-FollowRoadProbe -FollowRoadIsolated -FollowRoadVehicle` first records a
50-tile player jog with three normal followers. It then spawns one stationary
four-seat car, lets the three companions board normally, queues the player's
stock vehicle-exit action and walks the player away. Each real passenger must
exit and translate at least 0.35 tiles within three seconds of getting out.
The report separates exit latency from first movement; `SC_FOLLOW_CAR` records
the decision and navigation state. Only fixture placement uses relocation.

```powershell
.\scripts\Invoke-LiveSandboxTests.ps1 -FollowRoadProbe -FollowRoadIsolated `
    -FollowRoadVehicle -LivingFellowsOnly -NoSteam -IsolatedSourceBridge `
    -EngineSound -HiddenWindow -TimeoutSeconds 420
```

Run timing comparisons without a concurrent project gate. This fixture covers
an outdoor parked car; indoor garage exits remain on normal verified routing.

For a walking comparison, add `-FollowRoadWalk`. Use
`-FollowRoadCompanionId '<saved companion id>' -FollowRoadIsolated` to measure
one saved recruit while the others Stay away from the route. An optional
`-FollowRoadStartGap 16` starts that recruit behind the player, verifies the
actual gap after native placement, and releases Follow only when the player
starts walking. Unloaded placement or automatic recovery cannot silently turn
this into a close-follow test. The trace includes movement ownership, input age,
decision age and the blocking companion's movement and separation. The reported
gaps and pauses are diagnostic measurements; completing the route alone does
not prove that following is smooth.

## Lane-to-lane junction acceptance

`-DrivingProbe -DrivingTurn -DrivingTurnSide Right` (or `Left`) uses the same
Casey Road / Victoria St junction and pins the horizontal approach. A native
upstairs room keeps the observer physically away from the road. Fixture car
preparation ends before driving; the recorder then only reads actual movement,
body condition, health, corner status and speed. It writes `turn-track-csv.txt`
every 250 ms and the original geometry to `turn-route-tsv.txt`.

`scripts/Test-IntersectionTurnsLive.ps1` runs three disposable clones per side
and version, sequentially. Supply `-SeedSave`, `-CandidateBridge`, the exact
0.27.34 checkout with `-BaselineProjectRoot`, and an `-OutputRoot`. It uses the
isolated bridge mode and preserves the original save and installed game bridge.
The baseline is explicitly observational (`-DrivingTurnBaseline`); its lane,
speed or contact defects are recorded without applying candidate pass criteria.

`-Resume` reuses only zero-exit results with matching bridge hashes. Independent
review can reject a raw-PASS run using `-RerunLabel <label> -RerunReason <reason>`;
the original index entry and console log remain in the rejected-run evidence.

Analyze `runs.json` with:

```powershell
python tests/live/analyze_intersection_turns.py <runs.json> --output <analysis>
```

The analyzer independently checks physical lanes, timestamps, displacement,
contact receipts, bridge/save identity and the same approach and exit in all
repetitions. `--plot` additionally needs matplotlib. `--partial` is diagnostic;
full acceptance requires twelve completed runs. Keep failed and excluded attempts
alongside the accepted set rather than silently pooling or replacing them.

`-DrivingProbe -TeamDriveProbe -TeamDriveJunctionProbe` dispatches a public
expedition car mission with two fresh recruited companions through at least two
separated mapped junction turns. Normal Decision and zombies stay active. The
probe records real journey contacts separately from the strict no-contact turn
checks, and retains raw planned routes and physical-track TSV files. It counts
mapped junctions only after observing the actual incoming and outgoing headings
near that junction, including routes selected after a public replan.

`-DrivingProbe -CompanionConvoyProbe` uses two native companion drivers: the lead
drives the checked road route and the follower copies its actual breadcrumbs
through the public `Driving.followVehicle` API. Decision is disabled in this
low-level native controller fixture. This checks the resulting physical convoy
line and body separation; it does not exercise the automatic Lua convoy order.
With `-CompanionConvoyPhotoOnly`, the probe instead reloads the retained passing
convoy save, verifies the existing SQL 5/6 cars against their recorded stopped
poses and photographs them. No cars are spawned or repositioned; this is a
photograph of the saved result, not a new movement acceptance run.

Controlled Home driving fixtures finish the public automatic camp-floor scan
before capturing their departure camp geometry. This prevents background stair
discovery from changing the camp fingerprint during the trip. The public Home
guard remains active. `-HomeTripArmed` additionally gives each fresh controlled
recruit one native crowbar before departure and inventory capture, so ordinary
self-defence can run at an occupied camp. It requires `-HomeTripProbe` and
`-HomeTripControlled`; it changes no skills, health or zombies.
`-HomeTripCampMargin 10` can mark an additional approach area through the public
camp-zone API before departure. The original core, areas and storage remain;
the captured arrival area includes that real forecourt. This is a separate camp
layout trial, not a pass for a blocked original boundary. No setup option counts
a car arrival as a completed Home handover or changes the public arrival guards.
`analyze_intersection_home_trip.py` audits completed public travel and native
save/restore separately from later cargo/base duty. It retains full-probe
failures in its JSON. `--require-fallback` additionally requires the historical
bumper-fallback exercise; a direct clear trip may legitimately record zero.

Driving probes save a final native PNG before publishing their summary. The
junction expedition also captures each mapped turn, the retained roadwork
checkpoint and actual arrival. Controlled Home trips capture dormancy and
restoration. Inspect these images alongside the movement receipts.
For turn and convoy photographs, the observer moves beside the held cars only
after the timed pose, health and collision measurements finish. The native cars
are never repositioned for a photograph.

`-TeamDriveStopScreenshot` (with the three expedition switches above) reloads
the retained construction-stop save and photographs its existing SQL 9 car;
it never spawns or repositions a car. `-TeamDriveBarricadeProbe` additionally
replays the original public expedition route from that stopped pose. The native
follower selects its passing offset; the probe moves no route points or car
poses. This diagnostic disables Decision after native restoration, uses a real
upstairs observer floor, and records body/driver health and native screenshots.
It is separate from a completed public expedition mission. Preserve rejected
diagnostic trials too, including a completed bypass rejected for two body points
lost while the car was still stationary before departure.

## Expedition departure cargo recovery

`scripts/Test-PzoDepartureCargo.ps1` uses the official PZO 2.2 engine and an
isolated seed-save clone. It creates two native recruits and real camp storage,
seeds cold sorting receipts with late inventory items and an item now held by
the player, then starts a wood expedition through the public mission API.
The real decision handoffs must release both stale receipts while preserving
every item's native owner. This is a focused departure check, not a complete
wood harvesting/return trip. `-BaselineBaseWork` stages the published 0.27.46
controller as a causal control; it is expected to remain blocked and fail.
Pass `-PzoJar`, `-SeedSave` and `-MediaSnapshotRoot` as for the other PZO checks.

## Combat CPU counters

Run the cleared-arena probe on a cloned save with a fixed zombie population.
Give `prepare_combat_cpu_probe.py` the existing arena probe, standalone package,
release number and a fresh output directory. The script prints the package path
to give the launcher and saves the prepared Lua as `probe.lua`.

Use regular mode for the 30-second frame measurements. Use `--counters` in
separate runs to count full edge classifications, unique directed edges, opened
topology batches and kiting inputs in 15 seconds of combat. The counter hooks
only enter a copy of the package. The census of furniture cells runs before
timing. Collect `combat-counters.csv` and discard runs with changed wave
populations or observer interference.

## Add-on compatibility

Use `-WithAddons <folder>[,<folder>]` to copy one or more Build 42 add-on folders
from the project into a disposable run and enable their mod IDs. Supply paths
relative to the project or absolute paths inside it. Each folder needs
`42/mod.info`. This switch also works with the other probes.

`-ApiCompatProbe` installs the frozen examples, Lua starter and API Test Bench.
It checks their active handles and Support rows, runs the normal bench cases
and saves a recruited person, a stranger and the add-on sections. Use a fresh
clone for this stage. Use the saved clone printed by the stage with
`-ApiCompatRemoved -SeedSave <stage-save>`. That run enables only Living Fellows
and the harness, checks retained sections, checks that the recruit stays and the
unrecruited stranger leaves, and checks the console for Living Fellows errors.

```powershell
.\scripts\Invoke-LiveSandboxTests.ps1 -ApiCompatProbe -LivingFellowsOnly -TimeoutSeconds 2400
.\scripts\Invoke-LiveSandboxTests.ps1 -ApiCompatRemoved -SeedSave $stageSave -TimeoutSeconds 300
```
