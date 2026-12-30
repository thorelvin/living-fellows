<!-- SPDX-License-Identifier: MIT -->

# Architecture

## Runtime shape

All project Lua lives under the single global `LivingFellows` table. `SCBootstrap.lua` loads core and gameplay modules, transactionally installs every long-lived lifecycle, faction, contract, map, save, game-start, and main-menu hook, and starts `SCRuntime.lua`. A failed install rolls back every hook acquired by that attempt and verifies the postcondition; repeated install/start calls remain idempotent. Runtime owns exactly one production `Events.OnTick` callback. It registers staggered decision, vitals, vehicle, restore, production-encounter spawn, private-debug spawn, UI refresh, and persistence work with `SCScheduler.lua`. `SCPerformance.lua` measures the 3 ms frame target, enforces shared work-unit quotas, profiles systems/actors, and raises a bounded load level during sustained pressure. Optional native-call tracing adds decision-subsystem, item-capture, edge-classification and UI-rebuild scopes; it is disabled by default so production calls do not pay instrumentation cost. Its only production cache namespace, `perception-square`, uses dynamic square/actor keys and is therefore protected by configured per-namespace and total entry caps plus a bounded incremental expiry sweep. The scheduler always runs critical combat/survival lanes before high, normal and background work; expensive perception, route, scavenging and production-house jobs retain their frontier across frames. Production encounter cadence is bounded independently of the private debug guarantee and still fails closed when no actor provider passes its gate. If the Java global appears after Lua bootstrap, the bounded spawn pulse rechecks the bridge and activates the runtime without requiring a reload.

`SCLifecycle` owns the shared companion absence rule. A current registry record, vehicle custody, incomplete restore, pending restore or quarantine keeps an identity present for work claims. Base work and fuel keep their existing query wrappers. Actors and runtime publish lifecycle phases. Work transport and trade can veto permanent retirement in that order before fuel and chef cleanup run as independent best-effort handlers. Infection observes death before provider checks. Runtime reports medical cause before community grief, diary updates and native retirement. A fault in a best-effort handler is logged with a per-handler cooldown and does not stop later handlers. The community grief report keeps its existing diagnostics behavior. Trade transfer checks and departure finalizers keep the caller's existing error and return handling.

Gameplay utility hooks are registered by their owners. Base Life observes newly verified item identities. Inventory changes notify Base Life, Encounter, and Medical in order before the index updates. Home Trip guards transfers, drops, and pickups while native custody is settling. Native sleep state takes precedence over Downtime's bed-rest probe.

Lifecycle reset first preflights pending action, spawn, persistence, registry, and native-actor ownership. It removes the central tick and focused inventory-container hook only after teardown can commit, then clears runtime Java-object references, resets decision/UI/core modules, and detaches on main-menu entry. A failed native removal or persistence cancellation keeps its management reference and blocks the destructive reset for a later retry. Runtime save remains disabled until startup and the complete persistence restore transaction have committed. `SCUI.scheduledRefresh()` is invoked only by the scheduler. Player container selection is observed by a narrow `ISInventoryPage` method wrapper and forwarded to `SCEncounter.onPlayerContainerOpened` without world polling.

## Module layers

The layer table classifies core services, composition roots and features.
Core can use other core APIs and composition boundaries. A feature that
answers a question from core provides a named role. Composition roots own
wiring across layers.

Declare the role's callable members in SCNamespace, then register the owner
from its own module using `SC.provideRole`. Core resolves the current owner
slot through `SC.role` at the point where it needs it. A list role uses the
declared order from `SC.roleProviders`. Keep the consumer's existing guards,
fallbacks and native call order when moving an application-specific query.
Start the namespace before any consumer or provider in an isolated test.

The [module-layer source check](tests/source/test_module_layers.py) validates
providers, declared members and test load order. Its empty pinned ceiling
rejects direct core-to-feature references, including in the native family.
The [module layer inventory](docs/module-layers.md) records both migrations.

## Engine calls

`SCCall` owns protected method lookup and invocation. Use `Call.method` for
receiver calls, `Call.static` for static calls, and `SC.GameplayUtil.call`
when the caller needs the value-first tuple. `SC.ControlUtil.call` delegates
through GameplayUtil for building and terminal services.

The [engine method name gate](tests/source/test_engine_call_names.py) checks
literal names at those helpers and at local functions that forward a name.
It accepts public bridge methods, Living Fellows Lua methods, and a manifest
of the used names from the pinned game jar and stock Lua. It counts dynamic
name sites separately. Build verifies the manifest against the installed game.

A resolved call that throws records its first message under
`[LivingFellows][engine]`, with up to 256 method names per session. Unavailable
methods keep their existing return values and stay quiet. See the
[game update checks](CONTRIBUTING.md#engine-method-names) for manifest refresh.

## Native action layer

`SCNativeActions` owns timed-action receipts, queue ownership, interruption
and rollback. Its core families cover combat, movement, traversal, visuals,
work, fire and fishing nets. The stock action still performs the engine
effect. The facade supervises the request and keeps its original result.

Dispatch applies its argument, climb, pacing, activity, visual and seating
steps in order. Its ordered route table declares action sets and two live
family predicates. Set and visual routes are indexed at load. Combat and
work predicates retain their positions relative to those routes. An evasive
movement route prepares the existing intent and continues to the movement
tail. Dispatch allocates no new table or closure per request.

Attack checks target, readiness, reach, provider, capability, receipts and
vehicle state in that order. It then prepares and executes the native swing.
Aim, cleanup, engine calls and receipt updates follow the original sequence.
The dispatch and attack matrices pin argument identity, results and engine
calls across these boundaries. The route source check also pins declaration
order and rejects dispatch-time allocations.

The facade asks declared roles for current orders, melee rules, companion
speech, camp work, exercise, care, ownership and service authorization.
Requester callbacks resolve the current vehicle, generator or cleaning
provider whenever they run. New stock-action wrappers currently use the
facade's existing starter and queue pattern. Feature-owned native action
kinds with a shared work kit are planned. [Role and gap inventory](docs/module-layers.md#native-family-migration)

## Voice, companion view and events

Dialogue owns authored pools and validates their shape. Extensions stay separate
from those pools, and merged candidates are cached on demand. Removing an add-on
invalidates its candidate caches and clears its own topics.

`SCCompanionView.snapshot` builds a fresh summary from committed companion and
panel data. Snapshots for hidden trip members omit the values Living Fellows
cannot show. Published order and activity IDs are independent of panel labels.

`SCLifecycle.contracts` declares internal event kinds, senders and public payload
fields. A gameplay emitter builds public payloads only when its event has a
listener. The API registers one lifecycle listener per subscribed event and
delivers independent copies on its background scheduler task.

## API

`LivingFellowsAPI.lua` collects add-on registrations in shared Lua without
depending on client modules. `SCBootstrap` seals them before binding persistent
world state. Client API owners bind voice, event, save and task registrations at
their respective lifecycle boundaries. The new layer depends on declared roles,
event and voice services, the companion view and the shared speech budget.

`SCApiDescriptor.lua` is the source for the frozen surface, public topic catalog
and generated reference. Add-ons exchange bounded plain data and use stable
companion IDs. `LF_AddonsV1` is separate from the Living Fellows save document.
Save callbacks run after Living Fellows commits, and saved sections remain when
their add-ons are absent. Since 0.27.450 the store also keeps `seen`: up to 256
add-on IDs that have reached `game.ready` in the save, oldest first. It backs
API 1.4's first-load flag. A loaded add-on's ID is never dropped, and an
unreadable list is kept unchanged and reports no first load.

Since 0.27.451, companion trust and bond changes reach add-ons as
`relationship.changed`, published only by `SCCommands.reportRelationship` once
the change is the live, saved command state. Staged copies report when their
commit makes them live. An order handler changes the live state and may still
roll back, so `issueOne` holds that actor's reports and reports once after the
commit. Add-on trust and bond changes spend a per-companion daily budget kept
in `record.addonAdjustments`.

Since 0.27.453, `SCCompanionExchange` runs API 1.4's item exchange on top of
`Trade.exchangeCompanion`, and keeps the receipts in the world document
section `companionExchange`. A receipt is scoped to its add-on and records the
companion and the sorted request. A refusal before anything moves uses no
receipt; a verified rollback records `rolled_back`; a rollback that cannot be
verified records `pending` with the trade recovery IDs, and reads
`rolled_back` once SCTrade has closed them all. An unreadable section is
quarantined and blocks every exchange until a readable one loads. Its
`inventory.transferred` event is the first owner-only event: the contract's
`audience = "owner"` makes the sender pass `{ owner }`, which `SCApiEvents`
uses to queue the payload for that add-on alone.

Since 0.27.454, `SCCompanionControl` gives API 1.4 add-ons LF's own entry
points into a companion: `order` issues follow, stay, guard or regroup through
`Commands.issue`; `emote` plays one of the 23 stock emotes through
`Relationship.playEmote` when the person stands still and no danger is near;
`moveTo` issues an ordinary `move_to` command. A move may replace only a
standing order (follow, stay, guard, regroup, camp duty). The module keeps no
movement of its own: it records the accepted command serial and, on the
existing one-second services slice, reads only its active moves. A move
arrives when `Decision.arrivedMoveSerial` reports that serial (recorded just
before the native arrival turns the order into Stay), is interrupted when the
serial changes, the companion is lost or its add-on is disabled, and fails on
a navigation terminal episode for its target or after 30 s plus 1.5 s per
meter (at most 5 minutes). A failed or disabled move whose serial is still
current gives a Stay order. The final state is stored first, then the
owner-only `move.finished` event is queued and the guarded callback runs.

Since 0.27.455, a move may be a route of 1 to 16 points, each with an optional
wait (0 to 600 real seconds) and emote, and may loop. Each leg is its own
`move_to` command with its own time limit. At a stop the module reads the
Stay serial that `Decision.arrivedMoveSerial` also reports (LF's arrival
changes the live command state in place), queues the owner-only
`move.reached` event, and holds while that serial stands. The stop's emote
plays only while the companion is still and safe, within at least 3 s. The
next leg waits out danger, an unloaded point or a camp worker who cannot stop
yet, inside its own limit. A point that is now taken ends the route as
`no_path`. A final stop with no wait reports arrival even if a newer order
came in that same second, as a single move does. `stopMove` ends the add-on's
own active move at once: it gives Stay if the move is still the order, and
the callback runs before the call returns.

Since 0.27.456, `SCPlaces` gives API 1.4 add-ons watched spots and place
words. A watch is a circle (1 to 100 m, measured from the middle of its
square) or a box of whole squares (up to 200 m a side), with an optional
floor. On the existing one-second services slice the module reads the local
player's position once, checks every watch with a few comparisons, and only
then calls back and queues the owner-only `place.entered` event, so a callback
that watches or unwatches cannot skip another watch. A watch fires on each
entry from outside; one set while the player is already inside waits for the
next entry. Each add-on holds at most 64 watches; they last one session and a
disabled add-on's watches end at once. `describe` classifies the building
footprint at a point through `ExpeditionPlaces.describeBuilding` (house,
store, gas station, police, fire station, other building, or outdoors) and
finds the nearest street through `Factions.describeLocation`, measured from
the building's middle or from the point outdoors. It then writes the
approved phrase. The last 128 described squares are kept for the session,
because the street lookup reads the whole map's street data.

Since 0.27.457, `SCPeopleEscort` lets an API 1.4 add-on escort a stranger it
spawned itself. The escort starts with `Commands.beginEscort`, the same
membership transition as a household's field trial: the stranger becomes a
following companion, so LF's follow, boarding and squad fighting apply as
they are. While the escort holds the person, every door that picks
companions treats them as a person, not a companion. The doors are:

- `Commands.issue` refuses orders and dismissal (`person_escorted`);
- `Interaction.availability`, the context menu and the item windows show one
  lock line built from `Places.describe` words, and Talk and first aid stay
  open;
- camp jobs, expeditions, trips home and convoy driving refuse them;
- the add-on companion calls, views and death events see them as a person.

On the one-second services slice the module judges each escort: the person's
death, the player's death or two minutes more than 100 m away, the optional
game-hour limit, or both on foot inside the circle. `Commands.endEscort`
makes the person a stranger with order `stay` and a fresh stay clock, then
the module sends the owner-only `escort.finished` (in that order since
0.27.462, so an arrival's conversation opens with a stranger). A seated person is released once they
are on foot. A failed release is retried every five seconds, and a body
keeps its hold until the vitals task retires it, so its death is told as a
person's. The escort is saved with the person as a receipt that
`SCPersistence` captures, validates and binds back like the sent-away and
turning receipts. An escort whose add-on is gone or disabled ends quietly. A
stranger told to stay holds that spot through `People.holdNeutral` in
`Encounter.update`.
Handles carry a per-session prefix, at most 32 finished moves are kept per
add-on, and nothing is saved. A camp worker who cannot stop yet refuses an
add-on order or move, and `Commands.dropPendingOrder` removes the retry that
refusal queued. Since 0.27.462, a move whose first leg is refused because
another LF action owns the companion (`action_owned:*`, such as settling at a
container to loot) is `companion_busy` too, not `move_refused`; later legs
already wait such a refusal out within their limit. Job plans from 1.4 add-ons may add `{ "emote", name }` steps,
which play once under the job's supervisor token.

Since 0.27.458, `SCPlaceClearing` gives API 1.4 add-ons one-time zombie
clearing. `lf.places.clear` runs one bounded pass of `SCSpawnSafety`, the same
preparation LF uses before its own arrivals, in skip mode: a zombie the
player can see, or one chasing someone, is counted as left and the pass goes
on, where LF's own arrivals refuse the spot. The circle is measured from the
middle of its square to its exact radius, on any one floor. The pass steps on
its own 100 ms background task, which `SC.Scheduler.setEnabled` wakes for a
clear and puts back to sleep when none is left, at most four clears a pulse
in turns. Each add-on runs one clear at a time and ten a game day; the count
and the 32-entry journal last for the session, and nothing is saved. The
owner hears `clear.finished` with the removed and left counts. A spawn
request with `clear` stages its ledger row, waits for its own clear (at most
40 s), then picks and checks its square as usual, so a zombie left near the
spot fails the arrival through the ordinary check.

`SCPreparedPlaces` saves each placement square before attempting its native
effect. A completed survey stays in memory while sight alone prevents
placement. Retries check the chosen squares, and a square that becomes
unusable invalidates the survey. Discovery uses saved note, item and body
squares, including a body square in a world with zombies disabled. Blood
squares count when those other squares are absent.

Since 0.27.466, `SCDoorProtection` holds doors and windows shut for two
owners: the Evacuation's shelter and API 1.4 add-on protections
(`SCPlaceProtection`, `lf.places.protect`). A protected object is an `IsoDoor`
(every part of a double or garage door), a player-built door or an intact
`IsoWindow`; barricaded, padlocked, broken, smashed and glass-removed ones,
and anything another owner holds, are left alone. Each carries one
`LF_DoorProtection` marker in its modData with its owner `<kind>:<id>` and its
own health, lock and key lock. Protecting adds 4000 health (topped up when it
falls below the original plus 2000), locks the object, and closes it quietly
once no local player can see it. A double door closes through the game's
`IsoDoor.toggleDoubleDoor`, which replaces parts 2 and 3 with new objects
without modData, so the module protects them again from part 1 or 4, which
stay. An open garage door stays open, because the game's obstruction check for
it is private. Each owner kind answers, per object, whether it is protected,
only locked (a room door after the reserve is released) or ended. Ending puts
the health back (never raised; damage below the original stays) and, on a
closed object, the key lock and then the lock, and removes the marker.
Objects in squares that were not loaded are put back on `OnLoadGridsquare`
once LF's state is active, so a marker is never judged against a save not yet
restored. An older save's `LF_EvacuationDoor` marker is read as the shelter's.
The engine facts behind it (42.23): a door-using zombie opens a closed
unlocked door it thumps and never a locked one, from either side; door damage
needs two or more zombies within 1.5 m; a locked window holds against a
zombie standing outside.

`SCPlaceProtection` keeps the add-on records. The building and its outside
doors and windows (floors 0-2) come from LF's own house descriptor
(`Factions.oddballHouseAt`, houses the player has seen allowed); `scope =
"room"` adds the doors of the room at the point, at most 8, and a protection
holds at most 128 objects. Four per add-on and sixteen in all are protected at
once. After `player_arrived`, a room whose doors wait for the player counts
for neither, and at most sixteen rooms wait; the oldest opens first. The 1 s
`computer-services` slice ends a protection when the player comes within 12 m
of the building's footprint on any floor, when its add-on is missing
(`bindOwnerCheck`) or after 168 game hours, and tops up at most 24 objects a
pulse, in turns (measured live at about 0.03 ms an object). Records are saved in the world document section
`doorProtection`. An unreadable section is quarantined, and until a readable
one loads no protection starts and no marker is touched. `Factions` refuses a
protected building to LF's own households, Strange Folk and quests
(`house_protected`).

Since 0.27.467, an API 1.4 Folk definition with `where = { at, radius }` is a
placed Folk. `SCFolkDefinition` copies the home (whole map coordinates, level
-32 to 31, radius 1 to 30, default 20) and the optional `protect` and `clear`
into the template's `placed` field; the binder refuses a home off the map. The
registry (`SCOddballs`) keeps placed rows out of the random pool: no
`ambientEligible`, no share of `oddballMaxActive`, no `lastSeedDay`. They share
its one pending first spawn, its seeded ledger and its retirement, so a placed
Folk appears at most once a world and never after death. `SCPlacedSites`
activates them from the faction background pulse (phase `placed`, between the
world and the Strange Folk phases): at most one try a pass, the nearest home
within `factionWakeDistance` (100 m) whose add-on is present and whose retry
time has passed. A try needs the whole house loaded (`Factions.placedHouseAt`,
which unlike the random houses also takes one the player has seen or is
standing in, and one with no ground-floor doors; only a burned house is
refused), refuses a home in the camp, a safehouse, a protected building or one
another group holds, runs the one optional clear and waits for it, then looks
for the spawn square: the home or the nearest clear square inside the radius
no player can see, in a fixed spiral of at most 128 squares a pass. The house
is scanned once a session (about 8 ms for a two-storey house, measured live),
and only after every refusal has been checked from its bounds, so a home that
waits never reads its house; later passes only check that it is still loaded
and free. The spiral of 2821
offsets is filled by distance buckets while the game loads: a comparison sort
took about 70 ms and even the bucket build about 7 ms, too much for the frame
that activates a Folk (that pass now takes about 4 ms). An outdoor or
too-large home uses its own square as the territory. Each refusal sets a
bounded retry time (2 s while unloaded, 30 s with no clear square) and one
support-report line; after a native spawn that fails, the next try waits 30 s
more each time, at most 5 minutes. `protect` starts a home record in `SCPlaceProtection`
(`startHome`): no add-on share, no day limit, ends at 12 m or when
`Oddballs.placedHolding` says the Folk is dead, gone or joined. Until a placed
Folk has appeared, `Factions.candidateAt` refuses its building to LF's own
households, bandits and Strange Folk (`house_reserved`). The faction leash is
the radius, `moves = "post"` holds the home square and `"pace"` walks the room
at the home or a small round outdoors (`SCFolkMoves` `anyArea`).

Since 0.27.468, a placed Folk can take `moves = "route"` with `route = {
points, hours }` (API 1.4 only, and only with `where.at`). `SCFolkDefinition`
copies 2 to 16 points, each a whole map square within the radius of the home,
on any level, with an optional `wait` (0 to 600 s, default 0), `emote` (letters
only; the binder checks it against `SC.Relationship.isEmote` once the client
is loaded) and `say` (plain text or `{ translate = key }`, at most 189
characters), and optional `hours = { from, to }` (whole hours 0 to 23, not
equal, wrapping past midnight). The binder gives the `route` style of
`SCFolkMoves` the points, the home as its post and a `say` callback that speaks
through `Oddballs.say` with beat `route<n>`. The style keeps a state per body
(the point it walks to, the leg's deadline, the stop's hold) and per Folk for
the session (each stop's line clock in world hours, the points already
reported as skipped), so a body made again keeps them. Each update: outside
the hours, the state is dropped and the Folk walks home and holds it (the post
behaviour); with no state, after a rest or after more than 5 s without an
update (a fight, an unloaded body) it starts at the nearest point, on its own
floor first. A stop begins within 1.25 m of the point's centre on its floor
(0.05 tolerance, as navigation's); navigation's own `arrived` is not used,
since after a fight it can be for a recovery waypoint. The stop cancels the
walk, plays the emote (retried for 3 s; a played emote holds the stop at least
2.5 s), holds `wait`, and says the line once if the player is alive, on the
same floor and within 16 m, and that stop's line was not said in the last 10
game minutes. A leg gets 30 s plus 1.5 s a meter (at most 5 minutes); an
unloaded point, a timed-out leg or three refused requests skip the point with
one support-report line per point, and when every point has been skipped in a
row the Folk holds home for 30 s, then starts again. Legs and the walk home go
through `Navigation.request` with `engineRoute`, the game's pathfinder, as the
hitchhiker's scripted walks do: with LF's sliced search the update took about
2.4 ms on average live (most of it the search, about 3.4 ms a call), with the
engine about 0.13 ms. A live native path is left alone.

Since 0.27.469, `lf.groups.define` (API 1.4) adds add-on households.
`SCGroupDefinition` (core) copies a definition at file load: `kind =
"household"`, one to four members (an identity with a gender and both names or
neither, an optional personality and background; `appearance`, a `kit` of up to
20 items, a `weapon`, `skills` and a `relationship`, as `lf.people.spawn` takes
them), a `label` of up to 48 characters, `where`, `protect` and `clear` as for
placed Folk, and `firstDay`/`lastDay`; four an add-on, sixteen in all. At the
seal `SCAddonGroups.binder` checks each member with `SCPeopleSetup.validate`
against the game's data (a refusal is logged with the member's path and
`lf.people.spawn`'s rule) and keeps a template. A household is LF's own
`barricaded_household` group marked `addon = { id }`: `createGroup` takes the
template's people (`member.addonIndex`; the authored gender, names and outfit
over a generated identity; roles by order), the label as its name, and
`profileFor` gives each first body the background, personality and
relationship and, in `initialize`, the appearance and skills
(`SCPeopleSetup.apply`); a kit or weapon replaces `addGear` entirely, so the
add-on lists a household's barricade tools. A random household is made first
by `productionPulse` when the daily roll succeeds (a pending house search
remembers it). A placed one shares `SCPlacedSites` with placed Folk (the
nearest waiting home of either kind): the building at the home
(`Factions.placedHouseholdAt`: the placed Folk refusals, a real building, a
ground floor), the clear, clear ground-floor squares of the house no player
can see (128 a pass), the home protection (`startHome`, released at once if
the creation fails), then the group with no spacing rule. The `addonGroups`
save section (version 1, at most 256 entries) records each group made, once a
world; `lf.groups.get` (`SCApiGroups`) reads `SCAddonGroups.status` from that
ledger and LF's group record. Until it appears, a placed household's building
is reserved from LF's own groups; its protection lasts while someone
unrecruited lives there (`SCAddonGroups.holding`). A household whose add-on is
missing skips the household work in the faction pulse and leaves once unseen
(`retireMissingGroup` since 0.27.470: bodies removed, members departed, `person.left`
with `addon_missing`, lifecycle `destroyed`); a recruitment trial holds it
back. Restore takes an add-on household's mark and four members.

A manual group stores its building ID when `lf.groups.place` accepts it. If
the building is blocked for its owner or cannot be resolved, the owner can
replace the assignment before the group is created. The save must succeed
before the reservation moves and the old home's spawn attempt is cleared.

Since 0.27.470 the same call takes `kind = "bandits"`: an add-on camp is LF's
own `bandit_camp` marked `addon`, defaulting to a 24 m radius (households 20).
`SCAddonGroups.arms` reads the members' gear at the seal: a firearm in any
kit or weapon (script `isRanged`; `getAmmoType` gives shotgun or pistol)
makes the camp armed, a kit with none makes it melee, and with no gear at all
`banditTierForDay` decides and `addGear` hands out LF's gun as for LF's own
camps (`firearmMemberKey`). `createAddonGroup` replaces the household-only
call; `createRolledGroup` makes the waiting add-on group of the roll's kind
first on all four production paths (pending and immediate, households and
camps), and `banditProductionPulse` remembers the pick across a house search.
Placed groups of either kind never count toward LF's limits for its own
random groups (`livingGroupCount`); LF's camp limit defaults to three.
`where.radius` is the chase distance (`SCFactionBehavior.pursuitLeash` reads
`SCAddonGroups.leash`) and caps a camp's patrol ring; 0.27.469 households
ignored it and chased 15 m. Camp members are the add-on's people for reads
and events only: `SCPeopleStrangers.isCampMember` makes `SCAddonDialogue` and
`SCInteractions` refuse them. Capture (`departBanditMember` with
`bandit_captured`) sends `person.left` `captured`; a let-go bandit, and a
household member who moves on or arrives as a refugee, sends `departed`.
`SCAddonGroups.status` reads a captured member as `prisoner` while
`formerBandit` holds and `recruited` once `SCPeopleStrangers.recruited` writes
`prisoner_joined` into the camp's history. A missing add-on's camp leaves
unseen like a household (`retireMissingGroup`) and ends `dispersed`.

Since 0.27.471, `SCAddonStandoff` runs `lf.people.standoff`: one to four of
an add-on's strangers rob the player with LF's own bandit code. A standoff is
a scene, not a faction group: a camp-shaped table (`members`, `bandit`,
`house.anchor`, `standoff = true`, the add-on's `take` and pay time) that
`SCBanditEncounter`, `SCBanditToll` and `SCFactionBehavior.standoffStep` accept
as they accept a camp, so the challenge, demand, toll quote, drop, pickup,
parley and fight are LF's. `SCEncounter`'s stranger update hands a robber to
`SCAddonStandoff.update` first; walkers pause it. `SCDecision` ranks that
encounter at `encounter_standoff` (110, a camp bandit's parley or fight)
while `pressing` holds: before the ending, or fighting with the player seen
in the last 30 s; walkers keep `encounter_with_threat`. The robbers stay the
add-on's strangers: `SCFactions` reads `phaseOf` into the allegiance facts and
`SCAllegiance` makes robbers and the party hostile only in `attacking` or
`grudge`, so companions hold fire until the fight; `hostileTargetFor` lets a
robber target the player; the hit handler calls `noteHit`. The ending is
judged at the turning point from the phase before and after each encounter
step (`turned`, `Encounter.lastTurn` for a refusal); `standoff.finished` is
owner-only. `holds` closes conversations (`danger`) and refuses interactions,
escorts and recruitment; `blocksLeave` refuses `lf.people.leave` until the
ending. Each robber's saved row carries the scene (`savedData`/`copySaved`,
refused whole as an escort's is: fighting or paid before an ending, a
companion's row, a foreign handle); the first restored robber rebuilds it and
the rest join by handle. The one-second services slice judges each scene
(owner missing, people gone, player dead, no contact in 60 s). Add-on
strangers at once went from two to four in the same release.

Since 0.27.459, `SCAddonDialogue` runs API 1.4 conversations: the model,
not yet a window. `lf.dialogue.define` copies a definition at file load
(`SCApiDialogueDefinitions`): up to 32 nodes, each with one to four Text lines
and one to eight choices that go to a node or close, with optional
`available` checks and `run` callbacks; 16 per add-on. Translation keys are
checked again against English at seal (`SCApiDialogue`). `lf.dialogue.open`
admits whom interactions admit: companions and the add-on's own strangers and
Folk, within 16 m on the player's floor with no danger near. One conversation
runs at a time. The person walks over through LF's Talk approach
(`SCPositioning.beginConversation`, no in-place reply, `keepOnCancel`), and the
first node's checks run on arrival. While it is open, a 250 ms background task,
woken only then, renews the hold with `Positioning.holdConversation` and
closes the conversation on danger, distance, a floor change, departure or
death. Checks and choice code run in the add-on's guard. A busy flag makes a
check read-only towards the conversation, and a lock holds clicks, opens and
closing while a `run` is going. A click names the drawing it came from, so a
repeated or stale click does nothing. The owner hears `dialogue.closed`, and
nothing is saved. `current`, `choose`, `close` and `listen` are the seam the
0.27.460 window draws through.

Since 0.27.460, `SCAddonDialogueUI` is that window. It listens to the model and
redraws from `current()` on every change; it holds no conversation state of
its own. It exists only while a node is shown, so not during the walk over,
and is removed when the model closes. It is a collapsable joypad window titled
with the person's name (`current().personName`), always on top, and not
resizable. It shows the node's lines, LF's refusal line
(`UI_SC_Dialogue_Refused`) after a turned-down choice, and one button per
visible choice; it grows from 440 to 760 px wide when a step is taller than the
screen. Each button carries the view number it was drawn for, so a stale
button does nothing. The X, Escape (`isKeyConsumed`) and gamepad B call
`close()` (reason `player`). The window takes and returns the gamepad focus.
A reload (`AddonDialogue.reset`) tells it to go without an event.

Since 0.27.461, a conversation may carry `topic = { label, under, available }`:
a label of up to 48 bytes and one of LF's three Talk topics (`check_in`,
`get_to_know`, `support`). An add-on gets 4 topics; 16 bind in all, in add-on
ID order, at seal (`AddonDialogue.bindTopic`; an unbound topic leaves its
conversation bound). `AddonDialogue.topics(id, "talk", under)` lists a
companion's topics and `topics(id, "menu")` a stranger's or Folk's own add-on's.
Each listing runs the add-on's `available(id)` read-only: under the busy flag,
so it can neither open nor close anything. The list is empty during a check or
while a choice's code runs. `readiness(owner, id, name)` is LF's own check (range,
floor, danger, an expedition, another conversation) and never calls the add-on.
`openTopic` runs readiness first, then the add-on's check again, then `open`.
`SCAddonDialogueTopics` draws them: Talk tab buttons after LF's own choices
(`SCUIDetail:buildTalk`), rechecking readiness every 500 ms in their own
prerender to grey them with LF's reason; and entries in the add-on's
`addon.interactions:<id>` submenu after its 1.3 interactions, greyed with
`SC.ContextMenu.reason`. A topic check the add-on's guard disables mid-list
drops its add-on's topics (`dropOwner`); the walk is over a copy. A Folk menu
choice may name `dialogue` instead of `run` (1.4 add-ons only, checked by
`SCFolkDefinition.copy`'s `options.dialogue`); `SCAddonFolk` greys it with
`SC.ApiDialogue.readiness` and opens it with `SC.ApiDialogue.open`, so a
disabled dialogue area refuses it as `api_unavailable`. Downtime owns a
companion in a camp activity and answers a conversation only in place, which
add-on conversations do not allow. So `open` ends that activity with
`Downtime.cancel(actor, "addon_dialogue")`, the same release a camp job uses,
and the model's pulse tries again once a second while the person is still on
the way. An asleep companion is unavailable and is not woken.
`SCPositioning`'s spot to talk from now skips a square someone else stands on
(`movingBlocker`). LF's route search only adds a crowd cost for one, so with
the goal itself taken it searched a wide area first; this applies to LF's
own Talk as well. `beginConversation` takes `engineRoute = true`, which add-on
conversations set and LF's own Talk does not: the walk over is a
`Navigation.request` with `engineRoute`, handled by the game's pathfinder
under LF's native lease. Found live: with people standing near the player, the
search under load restarted every time one of them moved, and ran past the
30 s limit.

Since 0.27.462, a route point and an escort may carry `say` (a line, plain
text or a translate key, at most 189 bytes) or `dialogue` (one of the add-on's
own conversations), not both. Both are checked when the move or escort
starts. `SCApiDialogue.atStop` runs them: it refuses a conversation when the
add-on's conversations are disabled, then calls `AddonDialogue.atStop`. A line
goes out through `Dialogue.emitResolved` with topic `addon.<owner>.stop`,
wherever the player is. A conversation goes through `AddonDialogue.open`, so
its 16 m, same-floor, no-danger and one-at-a-time rules apply. The result is
`said`, `opened`, or `skipped` with LF's reason, and `move.reached` and
`escort.finished` carry it as `talk` and `talkReason`. Both fields are absent
when the stop or escort had neither. `SCApiEvents` passes them only in that
shape. A stop runs its line or conversation when it is reached, before
`move.reached`. An opened conversation holds the route
(`AddonDialogue.isOpenWith`) until it closes; the stop's wait and emote start
then, and a newer order still ends the route. Only an arrived escort runs its
line or conversation, after the person is released. Any other end reports
`skipped` with the outcome as the reason, and a quiet end runs nothing. The
escort receipt saves both fields, and a restore validates them.

Since 0.27.463, `lf.player` has two calls for add-on encounters. `SCApiPlayer`
refuses both when the add-on's `player` area is disabled, then calls
`SCAddonPlayer`. `think(text)` shows the add-on's text (plain or a translate
key, at most 189 bytes) above the local player through the game's own
`HaloTextHelper.addText`, in white with the game's grey separator (without a
colour the halo draws green, its colour for gains such as a skill level), and
with `[` and `]` shown as parentheses so the text cannot carry colour tags. One
thought shows at a time (5 s across add-ons), each add-on waits 10 s between
thoughts (`think_cooldown`), and an asleep or dead player is
`player_unavailable`. Single-player has no chat window: vanilla creates it only
when `isClient()`. `hurt(wounds)` takes one or two `{ part, wound }` entries,
with the game's `BodyPartType` names and `scratch`, `laceration` or `pain`. A
scratch and a laceration use the game's `setScratched` and `setCut` with zombie
infection forced off. Pain raises the part's stiffness to at least 40. LF
refuses (`player_too_hurt`) below 50 overall health, and when the call would
leave more than two parts bleeding. A neck laceration is refused too. The game
drains overall health from bleeding only at the worst bleeding moodle: four
bleeding parts, or a bleeding neck. `lf.people.leave(id)` sets `personLeaving`
on the add-on's own stranger (`SCPeopleStrangers.leave`). It is refused for
another add-on's person, a companion, an escorted person, anyone being removed,
and anyone in a conversation with the player. `SCEncounter.update` then walks
them away from the player with `BanditCaptivity.walkAway`, as LF's refugees
leave; they take cover first if there is danger. The stranger cannot be
recruited while leaving. Once they have been unseen for LF's usual delay, the
stay-expiry path removes them with `person.left` reason `addon_leave`.
`personLeaving` is saved with the stranger and validated on restore.

Since 0.27.464, an API 1.4 Folk definition may carry `identity.background` (a
Living Fellows background ID, checked by `SCBackground` when the add-ons seal,
since background data is client-side), `skills` (exact `Perks` IDs mapped to
whole levels 0-5, at most 64; the game's `Perks.FromString` is an exact map
lookup that answers `MAX` for anything else, so Carpentry is `Woodwork` and
Foraging `PlantScavenging`) and `relationship = { trust, bond
}` (whole numbers 0-50). `SCFolkDefinition.copySkills` and `copyRelationship`
are shared with `lf.people.spawn` (`SCPeopleSetup`), so both read the same
rules. `SCAddonFolk` keeps the bound Folk's start by ID; `SCFactions`
`profileFor` puts the background and the trust and bond on the spawn profile
of the Folk's first body, and its `initialize` sets the skill levels with
`SC.Persistence.applySkills` after the background's own levels, as spawn does.
A refused skill write fails the creation (`folk_skills_unavailable`). A body
rebuilt from its save snapshot keeps the saved background and levels and gets
none of this.

`lf.folk.get(name)` (`SCApiFolk`, area `folk`) reads the add-on's own Folk only,
by local name, from saved records (`SCOddballs.folkRecord`: whether they
appeared, their ending, their group); it never scans actors. `SCAddonFolk.status`
answers a fresh `{ folk, stage, met, state, person?, companion? }` each call.
`state` is `waiting` before they first appear, `active` while their body is in
the world (also during LF's recruitment trial, with `person`), `recruited` once
they join (with `companion`), `dead`, `left` (walked off, also when their
add-on was missing, or left the player after joining) or `retired` (any other
ending). `stage` stays the add-on's own: `Oddballs.retire` no longer writes its
reason over an add-on Folk's stage. Joined Folk companions keep their Folk ID
in their command state (`state.folk`), and `Lifecycle.publishDeparture` passes
it to the internal `companion-departure` notice. `SCAddonFolk` turns a
departure into `dead` (reason `retired`, the cleanup of a dead companion) or
`left`, through `Oddballs.noteCompanionEnded`, which changes only a `recruited`
ending, so a later notice never rewrites the first. A joined Folk's death is
also read from the member record (`alive = false`).

Since 0.27.465 the API test bench (`tests/addons/api-test-bench`, never
packaged) registers as API 1.4 and holds one row for every call and event of
the full 1.4 surface. Rows for planned 1.4 steps skip, and a planned row fails
once its call exists, so each later step replaces its row with a real test.
`tests/api/bench_checks.lua` runs it in the add-on kit, and the live probe
`-ApiBenchProbe` plays its hands-on rows in the game.

See the [author guide](docs/api/README.md) and [API reference](docs/api/reference.md).

## Companion decision loop

The ordered preamble in `SCDecision.lua` samples perception, runs observers and
checks whether an existing action owns the beat. A hold that ends the update
keeps the companion from selecting a replacement action on that beat. Put new
perception and observation in the preamble at the point where their inputs are
ready. Add a hold there only for an action that already owns its companion.

Candidate offers run in their declared order before scoring and hysteresis.
A feature with its own inputs can supply an offer through its owner module.
Combat, medical and the main order choices use the shared decision context.
Add a priority for each new offered kind and verify its insertion order in
the decision-loop golden. Routine shelving (`logistics_routine`, 74) outranks
direct orders (`tactical_direct_order`, 56), so a recruited companion on stay,
guard, work, move_to, check_room or interact is barred from shelving; since
0.27.465 the last three are barred as well.

The cleanup list runs after selection and before delegation. Each entry
declares when it applies and how to handle failure. A cleanup can ignore a
failure, record a pending handoff, log an advisory refusal or block the
transition. Its owner retains control of any outstanding work. Add
kind-specific cleanup to the appropriate `early`, `afterWork` or `afterNeeds`
leave slot. Verify callback order and failure behavior in
`tests/gameplay/decision_loop.golden.txt`.

## Expeditions

`SCExpeditionKinds.lua` defines the eight **trip types**. The saved **mission
kind** is the existing schema field. A planner task, map target, progress
report and camp delivery each use their own public kind from the row.

| Trip type | Saved mission kind | Work block | Feature owner |
| --- | --- | --- | --- |
| Scout | `scout` | None | Expedition |
| Search | `search` | `search` | Expedition |
| Fishing | `search` with the `fish` request category | `search` | Fishing |
| Forage | `search` with the `forage` request category | `forage` and shared search receipts | Forage Expedition |
| Trap Line | `search` with the `trap_line` request category | `trapLine` and shared search receipts | Expedition Trap Line |
| Wood | `wood` | `wood` | Expedition Wood |
| Fuel | `fuel` | `fuel` | Expedition Fuel |
| Send Home | `home` | `home` | Home Trip |

The planner resolves its draft before launch. Dispatch derives the active type
from the plan, and restore derives it once the final itinerary has its native
work blocks. The resulting `tripType` is held in memory and excluded from
export. Saved and external values still use their original keys. Compatibility
lookups read their own namespace, including legacy unnamed records.

Every row declares the fields and hooks in `Kinds.contract`, using explicit
`false` when a facility does not apply. Shared code owns roster admission,
travel, timed return and handoff. Launch, repeat-plan policy, delivery,
debrief, planner choices, radio replies and specialized saved work are driven
by the row. Ordered hooks also select departure supplies, site return work,
route arrival, work safety and casualty recovery. Older itineraries can hold
more than one work block, so these steps preserve their original precedence.
Feature calls resolve their owner at runtime so modules can load independently.

`SCExpeditionPhases.lua` declares the outer phases, their owners and allowed
transitions. `Phases.set` has one assignment in play and checks the declared
transition when the pinned harness sets `SC_TEST`. Car, road and Trap Line
work maintain their own substates. The pulse runs the ordered trip and shared
steps, then routes any remaining travel leg. Schema restore stages legacy
walking descriptors through the same phase assignment and preserves accepted
original car phases. The schema table controls export and the matching restore
handler for schema versions 1–10.

### Expedition car trips

The car attached to an expedition has its own state and leg. `Car.States.rows`
in `SCExpeditionCar.lua` declares valid states, transitions and restore flags.
Use `Car.States.set` for changes. It checks transitions under `SC_TEST`.
`Car.active`, `Car.settled`, `Car.homeward` and `Car.recovering` let callers
ask about the current state. The scout phase still updates at the transition
site. For example, automatic boarding rollback keeps the previous scout
phase, while a recall publishes the rollback phase immediately.

`Car.pulse` runs within the route query reuse wrapper. Its ordered steps
check guards, parked and held states, the outbound deadline, car loading,
fishing return, missing and reloaded cars, then the current state handler.
The first boolean result stops the update. The runner clears its reused
context after each update, and a nested pulse leases a separate context.
Native operations and diagnostic calls stay in the stage that owns them.

Descriptor validation reads the persisted fields in order. Restore first
maps interrupted motion, then applies the saved radio hold, then uses road
or stream recovery when the radio hold does not own the trip. Verified
gear preparation and fishing return can restore their earlier state through
the same setter. The descriptor holds car identity, seat assignments, route
anchors, recovery budget and committed receipts. Live car references, native
tickets and retry timestamps are runtime fields. Active gameplay time spends
the recovery and parking budgets. See the [state and field inventory](docs/expedition-car-states.md)
for the save contract and legacy state and phase pairings.

To add a trip type:

1. Add its row and map the existing public keys and shared capabilities. Give
   every contract field a value, function or explicit `false`.
2. Put its work and specialized hooks in its owner module. Register that module
   in the runtime and test load lists. Reuse a shared pulse phase and its
   existing save schema where they fit. Add a phase or schema entry for a
   genuinely new transition or saved format.
3. Provide the planner text keys and select the shared controls through the row.
   Add UI controls or a public launch entry point if the existing ones cannot
   represent the new task.
4. Extend the trip contract and classifier coverage, then verify the expedition
   replay, source guards, compiler limits and the relevant native work and
   cold-reload paths.

A ninth type that uses the existing Search travel stages and planner controls
would still update the following files.

| File | Entry |
| --- | --- |
| `SCExpeditionKinds.lua` | Add a row. Reuse the shared departure, site, route, radio, HUD, work-safety and pulse policies or declare the applicable hooks and their order. |
| Feature owner module | Implement the row's native-work hooks. |
| `SCExpeditionPhases.lua` | Add the type to the existing phase rows it uses. |
| `SCBootstrap.lua`, `SCRuntime.lua`, `tests/essential/GameLuaOrder.txt` | Load the new owner and list it in the relevant pinned test groups. |
| `shared/Translate/EN/UI.json` | Add the planner and status text keys used by the row. |
| `tests/gameplay/expedition_kinds_contract_harness.lua`, `expedition_kinds_of_harness.lua` | Add the expected row and classifier cases. |
| `tests/source/test_expedition_kinds.py` | Add a new discriminator or owner exemption to the source inventory where applicable. |

A distinct map preview or repeat-readiness workflow also touches
`Expedition.previewMapTarget` or `Expedition.repeatReadiness`. A new saved
format adds an entry to `Save.schemas` in `SCExpedition.lua`. A new kind of
planner control needs a host in `SCUIExpeditions.lua`. The kind reference
check inventories literal and aliased accesses to trip discriminators and
work blocks. Reductions update the current exceptions within the fixed
per-function ceilings.

## Downtime

`SCDowntimeActivities.lua` defines 29 activities. Rest covers chair, bed and floor postures. Washing covers the companion, their equipment and dressings, and showers. Media includes TV, radio listening and setup, and computers. Reading and writing cover books and diaries. The dead have two separate owners for Study and Respect. Chores cover repair, crafting, mending, cleaning, tidying, gear and radio checks. Habits cover smoke and drink breaks. Check-ins, window watch, weather recovery, workouts and dirty-dressing replacement round out the table.

Built-ins use the validated Activities.add registration path. World initialization seals the catalog before restore. Each definition names its owner and applicable preparation, timing, entry, poll, approach, wait, completion and release hooks. It also declares which shared policies it uses, including furniture posture, cooldown, cadence, supply custody and optional diary observations. Modules bind their named functions once when loaded. A candidate or adopted activity retains the resolved definition in memory. Saved companion facts and item receipts use their original fields. Legacy requests and recorded facts resolve through the registry at their read boundary.

Offers pass through the ordered providers, then shared seat selection, request filtering and scoring. The controller reserves the exact target and supplies before requesting supervision. Activity hooks advance through approach, animation, wait, commit, verification and settlement as applicable. A refused release keeps custody under the owner until its native action settles. The decision layer still owns when a companion can do downtime.

To add an activity:

1. Add its row with the family, owner, applicable policies and an explicit value for every contract field. Reuse an existing provider and native phase where they fit.
2. Implement any new named hooks in the activity owner. Register a new module in `SCBootstrap.lua`, `SCRuntime.lua`, `GameLoadOrder.ps1` and the generated `GameLuaOrder.txt` so the owner and its tests load in order.
3. Extend the activity contract and classifier cases. Add replay cases for the new activity, including exact reservations, interrupted native actions and saved facts. Run the strict kind check, compiler checks and the matching native probe where one can reach the activity.
4. Add text keys only for the new player-facing behavior. Existing activity facts, voice topics and translation keys have their own save and dialogue consumers.

## Combat action types

`SCCombatActionTypes.lua` defines the 12 combat actions. Each row declares its movement, strike, withdrawal, weapon draw and scoring policies. The contract names the supported fields and the registry binds the named execution and offer hooks when combat loads. `SCNativeCombatActions.lua` owns the native animation and hit input.

Add a row with a value for every contract field and bind its named hooks. Extend the contract and action matrix to cover offer order, native call receipts, rejection and any state the action changes. Run the strict source check and a native probe that reaches the action. The source check pins the original offer-constructor ceilings and the documented geometry label used by the friendly-fire check.

## Combat pipeline

`SCCombat.lua` runs combat update stages in order, from lease and threat checks through target choice, rescue, retreat and action execution. Each stage can end the update with its own result. The update reuses an actor-owned context and clears its fields before returning it.

Target scoring applies ordered terms to eligible contacts, sorts them and validates the incumbent and a bounded set of candidates with live sight. Pair selection reuses the actor's context to compare viable offers under its target cap, preserve a viable withdrawal and commit or switch targets. Offer providers run in append order. Local kiting can replace their candidates before physical barrier, recovery and steering checks. The selected action carries its type through the lane, role and bookkeeping checks.

Overrun assessment combines ordered risk terms, threshold adjustments and exceptions into the assessment record. The retreat runner tries its sources in order, from safe ground and ladders through shared or remembered destinations, direct or routed movement, engine escape, tether, breakout and a corner fallback. Doctrine checks apply the travel leash before urgent exceptions, and the claim and rescue gates retain their existing role assignments, helper caps and physical clearance checks.

## Item custody

Item marks bind exact loans, carried stock, or recovered items to the system that currently owns their transfer. Four shared queries expose different views of that ownership. **Personal** is `SCPersonalItems.isProtected`, **Cargo** is `SCWorkTransport.isCargoProtected`, **Foreign** is `SCWorkTransport.foreignProtected`, and **Chore** is `SCBaseWork.choreReserved`. **Logistics** covers loadout and cargo handling. **Habit stock** and **Production** apply their own eligibility checks, as do fares, bandit raids, extortion, medical work, and Trade. A view can pass an item to another check after its local checks allow it through. Foreign ends with Personal, and Personal can call Cargo. Trade, bandit raids, Logistics, and habit stock can also call Personal. Production can call Foreign. The regression matrix records the effective answer, reason, and settlement side effects.

The custody inventory covers item claims, item metadata, and the other `LF_*` and `SC_*` names in the Lua payload. Several tags describe progress on the actor, a corpse, or a portable object. The chef output and prep tags identify the owner's exact items in the cooker, inventory, or storage. Their item records support recovery and do not supply a shared protection check. The Holder death column records each custody mark and its declared outcome. BaseFuel clears eight marks during retirement. Other marks follow their owner settlement or stay with the item. The generator reads two numbers from the Lua source rather than from the declarations. A *handler order* is the order of the registered `SC.Lifecycle.on` handler for that death event. A *clear position* is the mark's place in BaseFuel's retirement sweep. Each anchored declaration also records a fingerprint of the cited function's code. When that code changes, `tests/source/test_item_marks.py` fails until someone re-reads the declaration, corrects the trigger or effect if needed, and runs it with `--accept-death-outcome <mark>`.

Each owner registers its claims with `SCCustody` at load time. Cargo, Foreign, Personal, Chore, and the private consumers select the claims they need in their original order. The shared predicates in `SCCustodyWorkChecks` also let a view answer before its owner file loads. Per-view variants capture differences such as the exact floor-sort item versus its full stack. Earlier owner checks can settle a mark and later checks see the data at their original read boundary.

The source gate verifies one registration per classified custody mark, resolves the effective test load order, and checks the eight ordered retirement flags. BaseFuel asks the registry for those flags when clearing borrowed cargo on a departing companion. The registry binds view steps when their registrations arrive and reuses callback context during item scans.

Routine Personal custody checks protect trade recovery, quest items, foreign expedition fuel and favourites. Cargo classifies job ownership independently. Companions can equip favourite items they already carry, use favourite towels for native drying, and wash favourite dirty dressings where the native action allows it. Keepsakes retain their operation exceptions and exact-owner return. Separate quest, recovery and fuel claims still apply.

General custody queries hold an item when its modData cannot be read. An empty readable table has no marks. Chore remains the narrower query for known camp receipts, while the use and movement checks verify readable item data.

A claim's operation exception allows the scan to continue. A later claim can still hold the item. A stale production order clears before the remaining checks can report their own reason.

The public work-receipt check recognizes \`read\`, \`player_move\`, \`release_work_cargo\` and \`work_transport\`. The public personal-record check recognizes \`read\`, \`repair\`, \`restore\` and \`transactional_move\`. The exact personal owner can also use \`return_to_owner\`. Each exception applies to its own claim. Other holds still apply.

Raid loot uses the current personal ownership check. Extortion reads the current personal record with its saved owner and item key before considering an item as tribute.

An active vehicle unload claim protects pending cargo during routine inventory movement. The unload worker uses the job's verified transfer and settlement paths to put it away or return it to the trunk.

A recognized marked claim stays held when its deciding owner or required service is unavailable. A definitive owner decision can still allow the item, and an independently proved operation exception still applies. A missing owner uses the owner-unavailable reason separately from unreadable item data.

<!-- BEGIN GENERATED ITEM CUSTODY -->
| Mark | Owner | Writers | Settlement | Holder death | Views | Exceptions |
| --- | --- | --- | --- | --- | --- | --- |
| `LF_AuthoredNote` | SCNotes | `SCNotes.lua:Notes.createKey` | An exact handover makes the item accessible to the player and retains its note mark. | **Retain** (item remains with the body). The owner and name stay on the item through death and continue to protect it. | Authored note, work-foreign and callers of the shared note claim | An exact authored handover to the player, or sorting already read paper into marked storage. |
| `LF_BaseReturnOwner` | SCWorkTransport / SCLogYard | `SCWorkTransport.lua:Transport.retainBaseCargo`, `SCLogYard.lua:Yard.cancel` | Verified camp deposit clears the owner. A completed field return also clears it. | **Retain** (verified return deposit). Item already assigned to camp return keeps its carrier token through death. A checked deposit or field return clears it. No death scrub. | Cargo, Personal, Foreign via Personal, Logistics, Habit stock | Cargo exempts base_return_deposit and read, work_transport, release_work_cargo, player_move. It guards this carrier or a nil actor. Logistics guards its own carrier except for base-return deposit. |
| `LF_CarUnloadJob` | SCVehicleUnload | `SCVehicleUnload.lua:mark` | Delivery, rejected pickup, or verified cancellation releases the item. | **Clear** (`actor-retired-items` handler `base-fuel`, handler order 10, clear position 4 of 8; BaseFuel sweeps the dead holder's inventory). Remove only the marker from the body. The owner independently reconciles saved unload affinity when its worker is gone. | Cargo, Personal, Foreign via Personal, Logistics, Habit stock, Taxi, vehicle unload | An active exact unload job holds cargo through pending restoration and blocked transfers. Its own verified deposit and cancellation can settle the claim. A proved stale marker can be superseded. Missing job authority holds a valid marked receipt. |
| `LF_CleanConcentrateJobId` | SCBaseWork | `SCBaseWork.lua:selectCleaningPlan` | Return, consumption settlement, or a verified expired-owner release clears the cleaning loan. | **Clear** (`actor-retired-items` handler `base-fuel`, handler order 10, clear position 7 of 8; BaseFuel sweeps the dead holder's inventory). Remove only the marker from the body. Cleaning receipt reconciliation remains owner-specific. | Chore, Cargo, Personal, Foreign, Logistics, Habit stock | The reserved job must own the exact item. |
| `LF_CleanLiquidJobId` | SCBaseWork | `SCBaseWork.lua:selectCleaningPlan` | Return, consumption settlement, or a verified expired-owner release clears the cleaning loan. | **Clear** (`actor-retired-items` handler `base-fuel`, handler order 10, clear position 6 of 8; BaseFuel sweeps the dead holder's inventory). Remove only the marker from the body. Cleaning receipt reconciliation remains owner-specific. | Chore, Cargo, Personal, Foreign, Habit stock, Logistics directly | The reserved job must own the exact item. |
| `LF_CleanToolJobId` | SCBaseWork | `SCBaseWork.lua:selectCleaningPlan` | Return, consumption settlement, or a verified expired-owner release clears the cleaning loan. | **Clear** (`actor-retired-items` handler `base-fuel`, handler order 10, clear position 5 of 8; BaseFuel sweeps the dead holder's inventory). Remove only the marker from the body. Cleaning receipt reconciliation remains owner-specific. | Chore, Cargo, Personal, Foreign, Habit stock, Logistics directly | The reserved job must own the exact item. |
| `LF_CleanWaterJobId` | SCBaseWork | `SCBaseWork.lua:selectCleaningPlan` | Return, consumption settlement, or a verified expired-owner release clears the cleaning loan. | **Clear** (`actor-retired-items` handler `base-fuel`, handler order 10, clear position 8 of 8; BaseFuel sweeps the dead holder's inventory). Remove only the marker from the body. Cleaning receipt reconciliation remains owner-specific. | Chore, Cargo, Personal, Foreign, Logistics, Habit stock | The reserved job must own the exact item. |
| `LF_DressingWashJob` | SCBandageWashing | `SCBandageWashing.lua:W.acceptResult`, `SCBandageWashing.lua:beginBatch` | Return, replacement, or stale reservation cleanup clears the mark. | **Settle** (expired dressing job, known gone). Clear batch/review/assignment and runtime for proven gone worker. Item remains. A reviewed stale mark clears on later observation. | Chore, Cargo, Personal, Foreign, Logistics, Habit stock | An exact exceptWashJobId may bypass its own hold. |
| `LF_ExpeditionFuel` | SCExpeditionFuel | `SCExpeditionFuel.lua:register`, `SCExpeditionFuel.lua:F.prepare` | The loan return or verified delivery clears the tag. The mission/delivery liveness check also makes stale tags ordinary. | **Settle** (proof of a dead fuel worker while choosing replacement). Release exact lost acquisitions and clear located dead-holder items. Mark located donor as lost/returned. Absent or streamed-out member alone gives no proof. Delivery settlement still owns exact later work. | Personal, Foreign, Logistics expedition receipt, conditional BaseFuel reservation | The tagged carrier can use their own fuel. A missing authority holds a marked can whose requester is unproven or differs from the tagged carrier. |
| `LF_ExpeditionWood` | SCExpeditionWood | `SCExpeditionWood.lua:takeLog` | A proved failed pickup clears its provisional marker. A settled mission or released delivery receipt leaves the log free even if its tag remains. | **Retain** (mission or delivery row liveness). An individual death does not scrub the cargo mark. Shared mission/delivery can outlive its carrier. A positively stale mark is cleared on owner observation. | Personal, Foreign via Personal, Logistics via Personal, Trade via Personal, wood gathering, Habit stock via Personal | Without the expedition liveness query, the tag remains held. |
| `LF_ExpeditionWoodTool` | SCExpeditionWood | `SCExpeditionWood.lua:recordGearLoan` | A verified tool return clears the loan. Resolved missions also make stale tags free. | **Retain** (mission loan liveness and verified return). Keep the exact known tool loan until the wood mission/returned job resolves it or proves it stale. No blanket removal on carrier death. | Personal, Foreign via Personal, Logistics via Personal, Trade via Personal, wood gathering, Habit stock via Personal | The exact active borrowing member may use its own axe. |
| `LF_FarmReceiptId` | SCFarmWork | `SCFarmWork.lua:mark` | A verified delivery, return, or eligible cancellation clears the receipt. | **Settle** (known gone carrier after configured wait). At default 120000 ms exact saved receipt is consumed as carrier_lost. Separate staged milk/wool recovery remains in place. The check need not physically reach the dead carrier's item. | Cargo, Personal, Foreign via Personal, Logistics, Habit stock, farm work | Cargo allows farm_return and farm_deposit. Foreign holds any tagged item. |
| `LF_FieldBorrowedAxe` | SCFieldWork | `SCFieldWork.lua:markAxe` | Verified axe return or stale cleanup clears the loan. | **Settle** (end of field work, deferred axe return, or proven stale claim). A live active-order worker row can hold the tag; known death releases only the pending axe-return proof path. Missing identities retain restore or bounded 30000 ms grace. Clear exact stale tags when no live order owns them. | Cargo, Personal, Logistics, Habit stock, Foreign, field work, wood expedition gear, medical medicines/procedures | Cargo and Foreign consider later marks when FieldWork allows the item. |
| `LF_FieldCarryWorker` | SCFieldWork | `SCFieldWork.lua:completeIfFinished`, `SCFieldWork.lua:Field.stop` | Known stale carried harvest clears its marker. Verified shelving clears the carrier. | **Settle** (item observed by field owner). A dead/unrecoverable observed holder bypasses absent-worker grace; stale owner marker is cleared. Dormant registry/pending restore preserves it and an unproven absence gets 30000 ms grace. | Cargo, Personal, Logistics, Habit stock, Foreign, field work | Cargo allows kept_harvest_deposit for the exact carrier with no field order or axe mark. Other active claims can still hold the item. |
| `LF_FieldOrder` | SCFieldWork | `SCFieldWork.lua:mark` | Delivery, carrier handoff, or stale cleanup clears the order marker. | **Settle** (field order completes after all workers resolve or are proven gone). Completion does not need a dead worker returned. Current order/worker row can hold the mark until settled. Lazy stale-tag clear does not move any item. | Cargo, Personal, Logistics, Habit stock, Foreign, field work | Cargo and Foreign consider later marks when FieldWork allows the item. |
| `LF_FloorSortJob` | SCFloorSort | `SCFloorSort.lua:mark` | Verified cargo delivery or claim release clears the matching mark. | **Settle** (audit proves worker gone). Release the verified original ground claim and saved job affinity. A corpse-held item is not relocated or scanned just to clear its marker. | Cargo, Personal, Logistics, Habit stock, Foreign, floor sort | Cargo checks the claimed item and stack. Foreign checks the exact item first and can later reach Cargo. Missing BaseLife is held. |
| `LF_ForageFind` | SCForage | `SCForage.lua:Forage.take` | Verified camp deposit clears the find receipt. | **Retain** (verified delivery or ordinary receipt clear). Receipt belongs to active camp and survives actor death. The camp role check can change as native holder changes. Exact receipt clears on ordinary deposit. | Personal, Foreign via Personal, Logistics via Personal, Trade via Personal, forager work, Habit stock via Personal | Narrow hold requires the matching forager still carrying the find, including in a nested bag. |
| `LF_ForceEntryTool` | SCForceEntry | `SCForceEntry.lua:borrow/beforeTransfer`, `SCForceEntry.lua:F.step` | Verified return, released native work, or proven holder absence can clear the mark. | **Settle** (owner check proves borrower gone). Clear the mark on the observed exact tool. Crowbar stays on body or wherever it was moved. A restoring borrower preserves the claim. | Cargo, Personal, Foreign via Personal, Logistics, Habit stock, force entry | Foreign reaches the check through Personal and Cargo. |
| `LF_LogYardBundle` | SCLogYard | `SCLogYard.lua:mark` | Verified bundle, rope return, or job release clears the mark. | **Clear** (`actor-retired-items` handler `base-fuel`, handler order 10, clear position 1 of 8; BaseFuel sweeps the dead holder's inventory). Remove the bundle marker on the body, then let the yard settle saved affinity in its existing workflow. | Cargo, Personal, Logistics, Habit stock, Foreign, log yard | A recognized bundle stays held when the log-yard reservation query is unavailable. An answering owner can release a stale claim. |
| `LF_LogYardSplit` | SCLogYard | `SCLogYard.lua:markSplit` | Verified split settlement or stale, resolved split clears the mark. | **Settle** (verified split cancellation or expiration). Known lost/dead worker can release affinity after source square is loaded. Exact reachable world/actor marks may clear. Stale elsewhere is lazy. Do not replay work or reassign corpse items. | Cargo, Personal, Logistics, Habit stock, Foreign, log yard | Held when the log-yard reservation query is absent. |
| `LF_MealTinLoan` | SCNeeds | `SCNeeds.lua:Tins.tryMeal` | A verified deposit on a marked shelf clears the mark and the saved loan. | **Retain** (borrower is dead, no longer carries the tool, or has no saved loan for it). The mark stays on the tool but no longer protects it. The tool can be looted or stored like any other. | Cargo, Personal, Foreign via Personal, Logistics, Habit stock | The borrower may use the tool for their own meal (needs_consume). Nobody may haul it. |
| `LF_MedicKitLoan` | SCMedicKit | `SCMedicKit.lua:K.step` | Verified return or settled kit custody clears the mark. | **Retain** (ordinary exact return). Runtime reset cancels the active operation and in-memory claims; it does not erase the loan receipt. Verified ordinary return remains the mark-clearing condition. | Logistics, medical medicines/procedures, medic kit | Authorized medic can use contents of their own live loan. |
| `LF_PreparedPlace` | SCCustody | `SCPreparedPlaces.lua:placeThing`, `SCPreparedPlaces.lua:placeThing`, `SCPreparedPlaces.lua:placeThing` | Found and failed records end the custody claim. | **Retain** (item remains with the body). The marker still points to the preparation until its saved state ends the claim. | Authored note, work-foreign, corpse loot and corpse disposal. | The player can move and read prepared things. A missing, found or failed record releases the claim. |
| `LF_ProductionOrderId` | SCProduction | `SCProduction.lua:markCargo`, `SCProduction.lua:Disposal.saveToolLoan` | Delivery or explicit release clears cargo. Cargo clears a known dead order during a check. | **Retain** (order and exact cargo disposition). Worker loss releases quota/runtime claims, while order cargo can outlive the worker. Visible settlement or proven ended order can clear the mark. | Cargo, Personal, Logistics, Habit stock, Foreign, Production | Cargo permits production_deposit and production_release for this claim. A definite stale order is cleared. Later active claims can still hold the item. |
| `LF_ProductionToolKey` | SCProduction | `SCProduction.lua:Disposal.saveToolLoan` | Verified tool return or stale tool check clears both tool and order marks. | **Settle** (owner/job affinity release, then tool probe). An exact production tool receipt survives if still live. With sufficient job/order proof the next probe can clear stale tool and order marks. Unknown order state retains both. | Cargo, Personal, Logistics, Habit stock, Foreign, Production | Cargo allows production_deposit and production_release. Missing owner query holds it. |
| `LF_ProductionToolLoan` | Legacy reader only | No payload writer | Read-only legacy key. No payload writer or settlement. | **Retain** (legacy read only). Historical guard has no writer or known clear path. Leave payload untouched. | Wood expedition gear, medical medicines/procedures | None |
| `LF_QuestItem` | SCFactionContracts | `SCFactionContracts.lua:materializeQuestItem` | Trade clears the tags after accepted contract settlement or on a known inactive quest. | **Retain** (quest cancellation/completion or verified stale quest). Quest ownership is not a carrier death contract. The separate native taxi quest check is outside this mark's fate. | Personal, Foreign, Logistics, Habit stock, Bandit raid, extortion, Trade | Trade clears known inactive quest tags and holds unknown factions. Taxi checks the separate native quest flag. |
| `LF_QuestReward` | SCTrade | `SCTrade.lua:prepareCampRewardRows`, `SCTrade.lua:Trade.prepareQuestRewards` | Trade clears the tags after accepted contract settlement or on a known inactive quest. | **Retain** (quest cancellation/completion or verified stale quest). Quest ownership is not a carrier death contract. The separate native taxi quest check is outside this mark's fate. | Personal, Foreign, Logistics, Habit stock, Bandit raid, extortion, Trade | Trade clears known inactive quest tags and holds unknown factions. Taxi checks the separate native quest flag. |
| `LF_RefuelJobId` | SCBaseFuel | `SCBaseFuel.lua:Fuel.mark` | Return, consumption, or verified released affinity clears the mark. | **Clear** (`actor-retired-items` handler `base-fuel`, handler order 10, clear position 2 of 8; BaseFuel sweeps the dead holder's inventory). Remove only the marker from the body. Saved fuel receipt reconciles independently. | Chore, Cargo, Personal, Foreign, Logistics, Habit stock, Vehicle refuel, generator refuel | Missing BaseFuel holds it in Foreign and Logistics. Its live receipt must name the item. |
| `LF_SortBatchJob` | SCWorkTransport | `SCWorkTransport.lua:Batch.update` | A verified move, released batch, or retained-cargo settlement clears the mark. | **Settle** (known gone saved batch owner). Release saved batch and matching assignment. The native corpse retains contents and possibly marks. A dormant owner keeps the recovery receipt. | Chore, Cargo, Personal, Foreign, Logistics, Habit stock, batch sort | Owner check may settle a gone worker's batch. |
| `LF_TaxiPaid` | SCTaxiFares | `SCTaxiFares.lua:Fare.commit` | Uncommitted Fare.cancel releases its own mark. After confirmed cab removal, drops the committed ledger whose exact native items left with the cab. | **Retain** (fare cancellation rollback or verified cab retirement). Cab/fare transaction tag is independent of the current holder. Existing cancel/retirement decides the receipt outcome. | Taxi fare offer and cab retirement | Fare-only exact item reservation. Unrelated item checks do not use it. |
| `LF_TaxiReceipt` | SCTaxiFares | `SCTaxiFares.lua:finishReservation` | Uncommitted Fare.cancel releases its own mark. After confirmed cab removal, drops the committed ledger whose exact native items left with the cab. | **Retain** (fare cancellation rollback or verified cab retirement). Cab/fare transaction tag is independent of the current holder. Existing cancel/retirement decides the receipt outcome. | Taxi fare offer and verification | Fare-only exact item reservation. Unrelated item checks do not use it. |
| `LF_TradeRecoveryBuildId` | SCTrade / SCPersistence | `SCPersistence.lua:markCreatedItem` | Verified recovery or rollback clears the receipt. Detached builds also clear partial build tags when verified. Persistence clears the matching build mark after verifying reconstruction. | **Settle** (`actor-retiring` handler `trade`, handler order 20; the retiring holder's open trade transfers). Recover exact transfers in serial order or quarantine with retired endpoint; proof controls detached-build cleanup. Unresolved markers can remain. | Personal, Foreign, Logistics, Habit stock, Taxi, Bandit raid, extortion, Trade | Presence of this mark keeps the item with the pending recovery. |
| `LF_TradeRecoveryId` | SCTrade / SCPersistence | `SCTrade.lua:rememberRecovery`, `SCPersistence.lua:markCreatedItem` | Verified recovery or rollback clears the receipt. Detached builds also clear partial build tags when verified. | **Settle** (`actor-retiring` handler `trade`, handler order 20; the retiring holder's open trade transfers). Recover exact transfers in serial order or quarantine with retired endpoint. Unresolved markers can remain. | Personal, Foreign, Logistics, Habit stock, Taxi, Bandit raid, extortion, Trade | Presence of this mark keeps the item with the pending recovery. |
| `LF_TradeRecoveryState` | SCTrade / SCPersistence | `SCTrade.lua:rememberRecovery`, `SCPersistence.lua:markCreatedItem` | Verified recovery or rollback clears the receipt. Detached builds also clear partial build tags when verified. | **Settle** (`actor-retiring` handler `trade`, handler order 20; the retiring holder's open trade transfers). Recover exact transfers in serial order or quarantine with retired endpoint. Unresolved markers can remain. | Taxi, trade recovery | No shared Cargo hold. Taxi treats recovery state alone as held. |
| `LF_TraderKey` | SCTraderVisits | `SCTraderVisits.lua:issueKey` | Verified retirement of the exact car removes its pocketed key. | **Settle** (known active visiting trader dies). Existing visit policy stops and locks the parked car and attempts exact pocketed-key recovery or deletion. It does not scrub keys by marker across other items. | Trade, trader vehicle/key handling | The trader can retain or reacquire its exact key. Trade refuses any string marker. |
| `LF_TrapSupply` | SCTrapCraftWork | `SCTrapCraftWork.lua:hold` | Verified tool return clears the tag. Completed consumption removes the marked input. | **Retain** (ordinary job receipt settlement). The mark belongs to the active base/job receipt. Existing refunds/verified placement settle it; there is no death item scrub. | Personal, Foreign via Personal, Logistics via Personal, Trade via Personal, trap craft, Habit stock via Personal | Personal allows trap_craft, and requires the appropriate camp carrier otherwise. |
| `LF_TrapperCarry` | SCTrapperWork | `SCTrapperWork.lua:recordCarry` | Verified return clears the mark. Expedition delivery can also make a carried receipt inactive. | **Retain** (trap site or live expedition/delivery, then verified store). The site or delivery owns the receipt. It may outlive the assigned carrier, and normal storage clears it. | Personal, Foreign via Personal, Logistics via Personal, Trade via Personal, trapper/expedition receipt, Habit stock via Personal | Camp branch holds only when a camp trapper carries it. Expedition branch checks a live receipt. |
| `LF_UpkeepJobId` | SCBaseFuel | `SCBaseFuel.lua:Fuel.mark`, `SCVehicleUpkeep.lua:mark` | Return, consumption, or verified released affinity clears the mark. | **Clear** (`actor-retired-items` handler `base-fuel`, handler order 10, clear position 3 of 8; BaseFuel sweeps the dead holder's inventory). Remove only the marker from the body. The upkeep receipt is separately reconciled. | Chore, Cargo, Personal, Foreign, Logistics, Habit stock, Vehicle upkeep | Missing BaseFuel holds it in Foreign and Logistics. Its live receipt must name the item. |
| `LF_WorkReceiptBuildId` | SCWorkTransport / SCPersistence | `SCPersistence.lua:markCreatedItem` | Verified delivery, release, or reconciliation clears the receipt. Persistence clears proven detached build marks. Persistence clears the matching build mark after verifying reconstruction. | **Settle** (`actor-retiring` handler `work-transport`, handler order 10; then gone-worker reconciliation). Release exact proven selected cargo, otherwise quarantine unresolved/held items; proof controls detached-build cleanup. Preserve exact native item ownership during retries. | Cargo, Personal, Logistics, Habit stock, Foreign, transport | Cargo allows read, work_transport, release_work_cargo, player_move and releases known terminal receipts. Foreign holds a build tag regardless of receipt state. |
| `LF_WorkReceiptId` | SCWorkTransport / SCPersistence | `SCWorkTransport.lua:mark`, `SCPersistence.lua:markCreatedItem` | Verified delivery, release, or reconciliation clears the receipt. Persistence clears proven detached build marks. | **Settle** (`actor-retiring` handler `work-transport`, handler order 10; then gone-worker reconciliation). Release exact proven selected cargo, otherwise quarantine unresolved/held items. Preserve exact native item ownership during retries. | Cargo, Personal, Logistics, Habit stock, Foreign, transport | Cargo allows read, work_transport, release_work_cargo, player_move and releases known terminal receipts. A missing receipt holds. |
| `LF_WorkTransport` | Legacy reader only | No payload writer | Read-only legacy key. No payload writer or settlement. | **Retain** (legacy read only). Historical guard has no writer or known clear path. Leave payload untouched. | Wood expedition gear | None |
| `LF_WorkoutLoan` | SCNativeWorkout | `SCNativeWorkout.lua:prepareWeight` | Verified return or a proved different holder clears the loan. | **Retain** (ordinary observed loan return). Workout check can clear a proven holder mismatch, and live actor updates can return a loan. Actor reset has no Workout.returnLoan hook. No proof during restore preserves the receipt. | Personal, Foreign via Personal, Logistics via Personal, Trade via Personal, native workout, medical medicines/procedures, Habit stock via Personal | Only the verified borrowed weight is held. |
| `SC_BookLoan` | SCDowntime | `SCDowntime.lua:startBorrowedReading` | Verified return clears the mark. An unfinished loan is held. Logistics can deposit and clear a finished loan. | **Settle** (runtime actor reset, active borrowed reading). A verified return can clear a finished book or interrupted recipe magazine. Unfinished skill books or unreadable stock can keep the tag. | Logistics, reading loan, medical medicines/procedures | Shared views do not consult this marker. |
| `SC_ChefSupplyReceipt` | SCChefWork | `SCChefWork.lua:recordSupply` | Verified return, cooking completion, or cleanup removes receipt tokens from affected items. | **Settle** (`actor-retired-items` handler `chef`, handler order 20; the dead holder's exact cook job). Settle verified supply receipts and retire the job-owned heat state. Leave unproven/working artifacts to the cook owner; no generic sweep. | Cargo, Personal, Logistics, Habit stock, Foreign, Chef, wood expedition gear | Cargo/Foreign allow only the matching chef fire job receipt. Logistics has no comparable bypass. |
| `SC_GivenByPlayer` | SCRelationshipHelp | `SCRelationshipHelp.lua:Help.give/finalize` | Persistent gift provenance. No scheduled clearing. The gift is excluded from companion giveaways. | **Retain** (gift provenance). Gift provenance survives death without moving the item. | Companion gifting | Regular cargo, trade, and medical checks do not use this marker. |
| `SC_LootTransferUncertain` | SCEncounter | `SCEncounter.lua:commitTask/transferBatch` | Source-side ownership proof and verified carrier absence clear the mark. | **Settle** (verified exact source and absent/or separate carrier). Only the exact source-container check and proven nonownership can clear the item mark. Do not assume corpse contents or transfer result from death. | Encounter loot scoring only | No shared check protects this tag. |
| `SC_ManualEquipFor` | SCCombat | `SCCombat.lua:Combat.equipExactWeapon/pin` | A new manual order clears the old mark or advances the actor serial. A player take clears the matching equip-owner field. Medical still sees an existing serial. | **Retain** (deliberate equip clear or verified UI transfer). Actor release clears combat state without clearing this item mark. Existing explicit command/transfer may clear it. | Logistics, medical medicines/procedures, Combat manual selection | Logistics validates the serial against the owner. MedicalProcedures rejects either field directly. |
| `SC_ManualEquipSerial` | SCCombat | `SCCombat.lua:Combat.equipExactWeapon/pin` | A new manual order clears the old mark or advances the actor serial. | **Retain** (deliberate equip clear). Actor release clears combat state without clearing this item mark. Keep the serial's behavior distinct from UI transfer's owner mark clear. | Logistics, medical medicines/procedures, Combat manual selection | Logistics validates the serial against the owner. MedicalProcedures rejects either field directly. Player take clears the equip-owner field only. |
| `SC_ManualWearFor` | SCLogistics | `SCLogistics.lua:Logistics.equipExactWearable` | Player take clears the matching wear mark. A successful force-wear updates its owner. | **Retain** (verified UI transfer). A manual wear owner mark is left on the body unless the current native transfer policy clears it. | Logistics, medical medicines/procedures, manual outfit selection | Prevents automatic replacement of the marked garment. |
| `SC_PersonalOwnerId` | SCPersonalItems | `SCPersonalItems.lua:mark` | The keepsake mark is persistent. Verified restore preserves it and failed writes restore the prior state. | **Retain** (durable personal keepsake). Personal ownership on a surviving keepsake persists. Existing write failure rollback remains local to that operation. | Personal, Foreign via Personal, Logistics via Personal, Trade via Personal, Taxi, Companion gifting, Habit stock via Personal, Bandit raid via Personal, extortion personal record | Personal allows read, repair, transactional_move, restore and return_to_owner for the exact owner. |
| `SC_PreservationJob` | SCPreserve | `SCPreserve.lua:tag` | Verified delivery or return clears the mark. Cancelling the batch releases its claim, and a mark whose batch is gone no longer holds the item. | **Settle** (`actor-retired-items` handler `preservation`, handler order 21; the preservation owner handles a retiring holder). Stop the exact native action and release marks on the body. Preserve reviews lost cargo and another Chef can reclaim a station-held batch. | Cargo, Foreign, Logistics, Personal and routine supplies | Only the preservation job may move its exact batch through the native workstation and marked shelves. |
| `SC_TailoringLoan` | SCTailoring | `SCTailoring.lua:Tailoring.withdraw` | Verified return or proven replacement of the holder clears the loan. | **Settle** (runtime actor reset, active tailoring). Cancellation returns only verified stock items and may encounter pending transfer. An unresolved restored loan can retain the physical receipt. | Personal, Foreign via Personal, Logistics via Personal, Trade via Personal, tailoring, medical medicines/procedures, Habit stock via Personal | The tailoring operation can use a matching live action token and exact borrower. |
<!-- END GENERATED ITEM CUSTODY -->

## Camp job types

BaseLife accepts these job types when it creates or restores a camp job.
SCCampJobs defines and validates each job's admission, work, settlement and restore rules.
Built-ins use Jobs.define and their named hooks resolve on the current owner at call time.
World initialization seals job registrations before loading camp data. The table lists the shipped
creation sites and the operations with rules or dispatch for that type. All types also use the shared job state, lease, retry,
and role scoring logic. Operation names without a module prefix belong to
SCBaseLife.

An unregistered saved job kind settles during camp restore. The camp logs each kind and count after the restore commits. Job-owned item marks consult the committed jobs across all saved camps. Independent recovery receipts keep their own ownership rules. Unknown historical downtime kinds remain available as saved facts. Activity readers apply only registered definitions.

Ordinary dressing-wash supply blocks retain the exact batch for its assigned medic. Ambiguous native wash receipts use the bandage workflow's review and recovery path.

Fetch remains a supported single-item job for existing saves and external callers.

Releasing or blocking a stock transfer keeps its exact item or batch for retry. Explicit cancellation still settles cargo before removing the job.

A cleaner keeps the exact borrowed tools and mixture through a release or block. The owner returns verified loans during the ordinary cleanup or cancellation path.

Vehicle and fuel receipts wait for their registered owners when recovery is unavailable. A log-yard withdrawal also keeps its own owner when it belongs to another job type.

Active field, farm, cooking, dressings, floor sorting and medical work waits for the owner that can recover its claim.

The shared camp retry rules give missing prerequisites a one-minute recheck and keep the prior failure count. Failed attempts add a minute each time up to ten minutes. Confirmed progress resets the count. A floor sorter runs a bounded source and capacity probe before claiming more work.

Camp work owners report an exact target miss only after a conclusive read. Two consecutive misses invoke ordinary cancellation and custody settlement before the job leaves the queue.

<!-- BEGIN GENERATED CAMP JOB TYPES -->
| Type | Owner | Creation | Type-specific handling |
| --- | --- | --- | --- |
| `barricade` | `SCBaseWork`, `SCCommands` | `SCBaseLife.enqueueBarricadePlan`, `SCBaseWork.auditMaintenanceStep` | `BaseWork.update`, `cancelJob`, `jobScore`, `retireResidentJob` |
| `build` | `SCBaseWork` | `SCBaseLife.enqueueBuildPlan`, `SCProduction.placeMarker`, `SCUIContext.baseAction` | `BaseWork.update`, `cancelJob`, `jobScore`, `BaseWork.cancel`, `BaseWork.cancelJob` |
| `camp_craft` | `SCTrapCraftWork`, `SCCampCraft` | `SCTrapCraftWork.ensureCampJob` | `BaseWork.update`, `cancelJob`, `releaseJob`, `blockJob`, `jobScore`, `transientJobDelay`, `retireResidentJob`, `releaseGoneWorkerJob`, `BaseWork.cancelJob`, `BaseWork.reconcileExpiredJob` |
| `clean` | `SCBaseWork`, `SCDowntime` | `SCBaseLife.requestCleaning` | `BaseWork.update`, `cancelJob`, `jobScore`, `transientJobDelay`, `BaseWork.cancel`, `BaseWork.cancelJob`, `BaseWork.reconcileExpiredJob` |
| `cook` | `SCChefWork` | `SCChefWork.ensureFireCleanup`, `SCChefWork.ensureAutomaticJob`, `SCChefWork.requestMeal` | `BaseWork.update`, `cancelJob`, `jobScore`, `retireResidentJob`, `releaseGoneWorkerJob`, `BaseWork.cancel`, `BaseWork.reconcileExpiredJob` |
| `craft_supply` | `SCDowntime` | `SCBaseWork.auditRoutine` | `BaseWork.update`, `jobScore`, `retireResidentJob` |
| `farm` | `SCFarmWork`, `SCAnimalWork` | `SCFarmWork.audit` | `BaseWork.update`, `cancelJob`, `claimJob`, `jobScore`, `transientJobDelay`, `jobAllowsWorkReach`, `retireResidentJob`, `releaseGoneWorkerJob`, `BaseWork.cancel`, `BaseWork.reconcileExpiredJob` |
| `fetch` | `SCBaseWork` | Legacy fetch rows remain valid in saves and through the public enqueue API. The shipped scheduler creates `sort` jobs. | `BaseWork.update`, `cancelJob`, `jobScore` |
| `forage` | `SCForagerWork` | `SCForagerWork.schedule` | `BaseWork.update`, `cancelJob`, `releaseJob`, `blockJob`, `jobScore`, `transientJobDelay`, `jobAllowsWorkReach`, `retireResidentJob`, `releaseGoneWorkerJob`, `BaseWork.cancelJob`, `BaseWork.reconcileExpiredJob` |
| `gather_materials` | `SCGatherWork` | `SCBaseLife.ensureGatherJobs` | `BaseWork.update`, `cancelJob`, `jobScore`, `jobAllowsWorkReach`, `retireResidentJob`, `releaseGoneWorkerJob`, `BaseWork.cancel`, `BaseWork.reconcileExpiredJob` |
| `generator_service` | `SCGeneratorServices` | `SCGeneratorServices.request` | `BaseWork.update`, `cancelJob`, `releaseJob`, `blockJob`, `claimJob`, `jobAllowsWorkReach`, `BaseWork.cancel`, `BaseWork.cancelJob`, `BaseWork.reconcileExpiredJob` |
| `haul` | `SCBaseWork` | Saved and newly requested Haul jobs use the Sort type. Explicit source or destination requests keep the single-item route. Existing stock receipts keep their job and item IDs. | `BaseWork.update`, `cancelJob`, `jobScore` |
| `inflate_tires` | `SCVehicleUpkeep` | `SCVehicleUpkeep.queue` | `BaseWork.update`, `cancelJob`, `releaseJob`, `blockJob`, `claimJob`, `transientJobDelay`, `jobAllowsWorkReach`, `BaseWork.cancel`, `BaseWork.cancelJob`, `BaseWork.reconcileExpiredJob` |
| `maintain` | `SCDowntime` | Saved and newly requested Maintain jobs use Repair's work, scoring and retirement rules. Maintenance targets retain their separate maintain kind. | `BaseWork.update`, `jobScore` |
| `preserve` | `SCPreserve`, `SCPreserveRack`, `SCPreserveJar` | `SCPreserve.ensureAutomaticJob` | `BaseWork.update`, `cancelJob`, `releaseJob`, `blockJob`, `claimJob`, `jobScore`, `retireResidentJob`, `BaseWork.cancel`, `BaseWork.cancelJob`, `BaseWork.reconcileExpiredJob` |
| `production` | `SCProduction` | `SCBaseLife.ensureProductionJobs` | `BaseWork.update`, `cancelJob`, `claimJob`, `jobScore`, `jobAllowsWorkReach`, `retireResidentJob`, `releaseGoneWorkerJob`, `BaseWork.cancel`, `BaseWork.reconcileExpiredJob` |
| `radio_work` | `SCRadioWork` | `SCRadioWork.assign` | `BaseWork.update`, `cancelJob`, `releaseJob`, `blockJob`, `transientJobDelay`, `BaseWork.cancel`, `BaseWork.cancelJob` |
| `refuel_generator` | `SCGeneratorRefuel` | `SCGeneratorRefuel.queue` | `BaseWork.update`, `cancelJob`, `releaseJob`, `blockJob`, `claimJob`, `jobAllowsWorkReach`, `BaseWork.cancel`, `BaseWork.cancelJob`, `BaseWork.reconcileExpiredJob` |
| `refuel_vehicle` | `SCVehicleRefuel` | `SCVehicleRefuel.queue` | `BaseWork.update`, `cancelJob`, `releaseJob`, `blockJob`, `claimJob`, `jobAllowsWorkReach`, `BaseWork.cancel`, `BaseWork.cancelJob`, `BaseWork.reconcileExpiredJob` |
| `repair` | `SCDowntime` | `SCBaseWork.auditRoutine` | `BaseWork.update`, `jobScore`, `retireResidentJob` |
| `replace_bandage` | `SCMedical`, `SCMedicalVisits` | `SCBaseWork.auditMedical`, `SCMedicalVisits.audit` | `BaseWork.update`, `cancelJob`, `releaseJob`, `blockJob`, `jobScore`, `retireResidentJob`, `BaseWork.cancel`, `BaseWork.cancelJob`, `BaseWork.reconcileExpiredJob` |
| `sort` | `SCBaseWork`, `SCWorkTransport` | `SCBaseWork.auditSorting` | `BaseWork.update`, `cancelJob`, `jobScore`, `transientJobDelay`, `BaseWork.cancelJob`, `BaseWork.reconcileExpiredJob` |
| `sort_floor` | `SCFloorSort` | `SCFloorSort.audit` | `BaseWork.update`, `cancelJob`, `releaseJob`, `blockJob`, `claimJob`, `jobScore`, `transientJobDelay`, `BaseWork.cancelJob`, `BaseWork.reconcileExpiredJob` |
| `stack_logs` | `SCLogYard` | `SCLogYard.bundleAt` | `BaseWork.update`, `cancelJob`, `releaseJob`, `blockJob`, `claimJob`, `jobScore`, `transientJobDelay`, `jobAllowsWorkReach`, `BaseWork.cancel`, `BaseWork.cancelJob`, `BaseWork.reconcileExpiredJob` |
| `trap` | `SCTrapperWork` | `SCTrapperWork.ensureAutomaticJob` | `BaseWork.update`, `cancelJob`, `releaseJob`, `blockJob`, `jobScore`, `transientJobDelay`, `jobAllowsWorkReach`, `retireResidentJob`, `releaseGoneWorkerJob`, `BaseWork.cancelJob`, `BaseWork.reconcileExpiredJob` |
| `trap_supply` | `SCTrapCraftWork` | `SCTrapCraftWork.ensureAutomaticJob` | `BaseWork.update`, `cancelJob`, `releaseJob`, `blockJob`, `jobScore`, `transientJobDelay`, `retireResidentJob`, `releaseGoneWorkerJob`, `BaseWork.cancelJob`, `BaseWork.reconcileExpiredJob` |
| `unload_vehicle` | `SCVehicleUnload` | `SCVehicleUnload.queue` | `BaseWork.update`, `cancelJob`, `releaseJob`, `blockJob`, `claimJob`, `jobScore`, `jobAllowsWorkReach`, `BaseWork.cancel`, `BaseWork.cancelJob` |
| `wash_dressings` | `SCBandageWashing` | `SCBandageWashing.audit` | `BaseWork.update`, `cancelJob`, `releaseJob`, `jobScore`, `transientJobDelay`, `BaseWork.cancelJob`, `BaseWork.reconcileExpiredJob` |
| `wash_vehicle` | `SCVehicleUpkeep` | `SCVehicleUpkeep.queue` | `BaseWork.update`, `cancelJob`, `releaseJob`, `blockJob`, `claimJob`, `transientJobDelay`, `jobAllowsWorkReach`, `BaseWork.cancel`, `BaseWork.cancelJob`, `BaseWork.reconcileExpiredJob` |
<!-- END GENERATED CAMP JOB TYPES -->

The add-on planner enqueues namespaced kinds from its sealed registry. Those jobs share the camp queue and its existing capacity, lease and retry checks.

### Camp job retries

`SCBaseLife` schedules ordinary failures at one-minute increments up to ten
minutes, using the wall-clock milliseconds from `SCGameplayUtil.nowMs`.
Verified deposits, build stages and order progress reset the count. The
camp job registry keeps three short crowd pauses. A blocked order owns its
deadline. An add-on may set a fixed `retryMs` in its job definition.
Otherwise it uses the camp schedule. A third consecutive failed attempt
ends the add-on job in either case.
Claiming accepts one timed retry per runtime frame and spaces admissions by
at least 100 ms, including when several deadlines pass while the game is
paused. Busy or unavailable owners still gate their own work.

An existing access-change notification can advance a related deadline.
Older blocked rows without a saved deadline from this policy are staggered
on load. Barricades use the existing loaded-square identity lookup.
Two consecutive complete misses send the job through normal cancellation
settlement. Uncertainty and incomplete lookups cannot count as a miss.

## Core boundaries

- `SCActor` selects a version-pinned provider, validates native components, owns transactional spawn/removal, and is the only gameplay movement/action entry point.
- `SCActionSupervisor` is the actor-wide owner graph for Living Fellows work. It admits one exclusive action owner, records phase/deadline/receipt history, queues urgent survival work at checked cancellation boundaries, and permits an externally owned vanilla/third-party action only as a read-only busy state. Medical, locomotion, decision, and native-action adapters publish exactly-once terminal outcomes through this graph.
- `SCTerminalLocks` dispatches ten everyday/rare recovery kinds through the existing terminal window. The world ledger retains `#KINDS` seen/beaten entries and finishes its bounded tour before machine 19. Card recovery uses an independently seeded badge, checksum, gap order and candidate sets; only bounded progress is saved on the computer. State normalization accepts the additive `card` extension while preserving the existing damaged-record policy and old LICENSED operators.
- `SCTerminalLockCard` prepares progress separately from physical placement. Placement runs after the drawer claim, marks its receipt before insertion, excludes every interlocked container and matches cards by persisted seed rather than an object reference. A generic swipe ranks service/owner/other cards; an inventory callback validates and reads the exact selected owned item against the current nearby powered reader window. The card page registers that inventory event independently of companion transfer hooks; failed runtime resets restore menu-only registration without enabling transfers. Service encoding records completion before changing the physical card. The shared `SCTerminalLockPhysical` helper retains the code wheel's original surface/floor fallback geometry.
- `SCTerminalLockCardUI` paints masked stripe cells and measured-width digit choices inside the existing CRT viewport. Optional monochrome artwork fits the standard workbench's unused metadata area and disappears at the 70-column compact target. Smaller views retain text, checksum and choices. Companion help uses a distinct footer command, then peeks, speaks and commits the same gap; generic help remains explanatory. Swipe/read cues share the terminal's player-only UI sound path and existing window update owner.
  Kahlua does not honour Lua's weak-table mode, so the per-actor maps shrink only
  through the explicit `releaseActor` path: every retirement route (death, removal,
  world unload, failed-spawn rollback, removal quarantine, main-menu teardown) calls
  it, `trackedActors` enumerates what is still held, and `SCRuntime.sweepOrphanSupervisorState`
  reports -- and force-clears only registry-retired actors -- at a teardown boundary.
  `begin` distinguishes a refusal from a deferral: `urgent_dispatched`,
  `actor_owned_after_urgent_dispatch` and `actor_owned_after_preemption` mean queued
  urgent work took the actor for this cycle, so callers classify them through
  `isDeferredStatus`/`containsDeferredStatus` and retry on the next pulse instead of
  cooling the target down; `SCDecision` yields the pulse rather than descending its
  fallback ladder. An owner whose rollback verifier never succeeds is quarantined,
  then force-released exactly once after `actionRollbackQuarantineMs` -- and only while
  `SCNativeActions` reports no activity, so the release never races a live vanilla
  timed action. The force-release records a retry, so the failing owner backs off.
- `SCNativeActions` interprets every movement or action intent and reports success only after the native state/action was verified.
- `SCGuardPost` resolves explicit doorway and stair-landing Guard orders into
  stable positions on the protected side. It has no hooks or background scan;
  geometry and roster checks run only for those orders, with a short runtime
  cache. Commands persist only the cardinal protected side. Combat retains
  native swing ownership and personal emergencies; sustained squad disengagement
  releases all guards at that post through the existing Retreat command.
- `SCNativeTraversalActions` implements verified window, fence, wall, sheet-rope,
  and downed-state transitions. Every request still enters through
  `SCNativeActions.dispatch`; pacing, activity ownership, interruption, seating,
  and effect-claim guards remain centralized and execute before the handler.
- `SCNativeVisualActions` implements effect-free human signals, room sweeps,
  facing, conversation poses, and player-posture mirroring. Timed visual effect
  ownership and cancellation remain in the guarded `SCNativeActions` facade.
- `SCBanter` owns bounded party flavor and small social encounters. It remembers
  new-survivor pairs for the session, selects only calm visible non-hostile
  meetings, and stages both first greetings and occasional camp exchanges
  through `SCPositioning`; delayed replies, speaker quiet time, and party/actor/
  pair cooldowns prevent overlapping conversations. Its interior-state lane
  samples native `STRESS`, PANIC moodle transitions, and smoker-only
  `NICOTINE_WITHDRAWAL` for speech; deaf actors suppress sound dread, recent
  overrun refusal wins arbitration, and one rotating actor per pulse bounds the
  work. The lane never writes relationship state or affects decisions.
- `SCDialogue` owns deterministic candidate assembly and anti-repetition. Every
  actor retains its bounded per-topic history; common combat, danger, and signal
  lines additionally use a bounded party history only within the configured
  eight-tile hearing radius. Voice and mood variants remain actor-specific, and
  a fallback to actor-local memory guarantees that a small pool cannot starve.
  Optional register lines intersect the existing voice and mood axes without
  creating a new personality dimension; combat excludes aftermath registers
  while another live threat, player danger, or an overrun retreat remains.
- `SCDowntime` may select unread literature carried by the actor or borrow one
  exact item from nearby marked camp storage, prioritizing the dedicated
  `literature` category before its bounded fallback scan. The storage scan is bounded,
  withdrawal policy, reserves, personal items, and work cargo are respected,
  and every terminal path attempts to return that exact object to its source;
  retaining it on the actor is the lossless fallback if the source rejects it.
- `SCNativeCombatActions` and `SCNativeWorkActions` own action-family selection
  after admission. Combat impact/RNG and timed work/needs state machines remain
  colocated with their polling, cancellation, and rollback APIs in
  `SCNativeActions`; the family handlers cannot bypass those callbacks.
- `SCNativeMovementActions` owns the final provider-versus-direct path/vector
  dispatch after supported-intent and native-busy validation; the guarded facade
  retains movement admission and the verified native primitives.
- `SCWorkRoutes` owns the session-local candidate memory for repeated companion
  work trips. It stores only flat coordinates, caps the shared cache at 32 route
  variants, and can join a nearby proven suffix through a bounded open segment.
  `SCNavigation` remains authoritative: short fixed targets must prove an
  exact-cost open line, and every retained route edge is reclassified against
  current topology, hazards, safehouse, camp and actor policy immediately before
  movement. A changed route cools down and returns to the ordinary resumable A*
  path; combat, survival, moving and stealth-scored requests never use this cache.
- `SCHandover` owns after-death succession and the optional `LF_HandoverV1`
  journal (schema 1), independent of companion save schema 3. Native preparation
  uses a stock `IsoPlayer` with the exact native body snapshot. A durable committing
  receipt precedes NPC retirement; the receipt remains until a read-only native
  database check sees the ready token in primary row 1. Menu preflight replays an
  interrupted receipt through the native player store before vanilla routes a dead
  row to character creation. A retired identity is filtered from both save paths
  and every restore, including deliberately stale companion snapshots.
- `SCHandoverUI` wraps the primary death screen and ordinary creator. Only an active
  succession changes its spawn point. `SCHandoverNative` advances owned player
  loaders and native map streaming while paused, without advancing simulation.
  The old player uses the native idempotent death finalizer and retained corpse
  chunk saver; the selected NPC uses ordinary verified retirement without dying.
- `SCHandoverRescue` temporarily copies Follow commands into a shelter hold while
  retaining the saved order revision. Actual indoor arrival permits planned
  dormancy and the return of the single remote view to a suspended activity.
  Radio reports require native reception through `SCPickupRadio`; no reception
  means no acknowledged report. An on-foot mission member is detached at the same
  durable boundary as succession. Unsettled resource, car or delivery ownership
  blocks that candidate until the existing owner can finish. No zombie navigation
  state, path, movement flag or waypoint is changed.
- `SCRegistry` owns UUID maps and the `sc-` identity prefix.
- `SCBaseObjectRef` owns the persistent `LF_BaseObjectId` reference contract for
  camp storage and maintenance objects: bounded describe/copy/normalize/resolve
  operations, no read-side identity allocation, and fail-closed legacy records.
  `SCBaseLife` retains the base document, serial allocation, save schema, and its
  existing public resolver facade.
- `SCGatherWork` owns the resumable, camp-bounded floor scan for exact
  `Base.Log` and `Base.Plank` wrappers. It retains only cursor/cooldown runtime
  state, yields by square and object budgets, distinguishes incomplete evidence
  from proven absence, and delegates every mutation to `SCWorkTransport`.
- `SCFarmWork` owns bounded scans of marked Farm areas and dispatches the real
  Build 42 plow, sow, water, compost, cure, harvest, and water-fill actions. It
  rotates the scan budget across every Farm area and selects the highest-priority
  candidate in the slice, so multiple fields share attention deterministically.
  It maintains persisted receipts for exact borrowed supplies and harvested output,
  resumes or reconciles work after save/load from native plot and inventory
  postconditions, preserves a dynamic replanting seed reserve, restricts remote
  work to daylight, and never plows ground that was not already a farm plot.
  Its event speech uses deterministic chance plus actor/party cooldowns, remains
  silent near threats, and never participates in action admission or completion.
- `SCAnimalWork` extends that same farm lane for chickens, cattle and sheep in vanilla animal
  zones wholly within the camp's 30-tile work reach. It adds no scheduler, event,
  role or storage category. Resumable audits inspect at most 16 squares and
  32 animals per slice, eight cached zones of at most 256 chicken-only or 1,024 livestock tiles, and eight
  hutches/troughs per zone; shared work units and a 1.5 ms yield boundary
  retain the frontier. Supported mixed pens share ordinary care; unknown species
  cannot authorize irreversible policy, and Strange Folk animals remain protected.
  Two workers per zone and one per device hold expiring runtime claims.
  `SCAnimalShearing` uses that same lane for mature ewes/rams. It validates
  each native shearing increment against a bounded before/after ground snapshot,
  binds one exact `Base.WoolRaw` ID per fleece unit, and shares farm output
  receipts and tool loans. Carry/storage/receipt room is reserved before another
  native debit. Ground and carried receipts survive reload; cancellation releases
  proven ground items for normal sorting. Unknown output is never recreated.
  Optional version-1 wool metadata and species-aware CowMilk/SheepMilk fields
  retain the existing farm and animal save schemas. No new per-frame service runs.
  `SCFarmWork` retains exact supply loans, egg receipts, delivery and cleanup;
  `base.farm.animals` version 1 stores scalar summaries, cooldowns and up to
  128 known native bird IDs per pen, preserving unknown future versions.
  Missing birds retain their identities across audits/reloads; only observed
  deaths retire them. The eight-pen limit never evicts this safety evidence.
  Action callbacks read current permission
  and ownership without rescanning. The Lua adapter binds stock timed actions
  to the exact companion and native device, independently of player UI/queues.
  On 42.22.2 a trough holds feed or fluid, so separate devices are required.
  Fertile eggs are protected. Dusk closing requires every retained bird ID in
  a roost or nest, with a strict native recheck at commit. Late birds keep the
  door open; native dawn opening remains required. Feed-horizon breeding
  management and irreversible culling stay disabled until their native evidence
  and live acceptance pass; the cull policy only proposes an ID and has no
  kill/butcher dispatcher. See the dated animal probe report for evidence.
  Cattle donations exclude human food. Water jobs yield after two donor trips,
  preserving their high-water continuation for the next audit. Milking has one
  daily cow/job identity, a bounded vanilla movement hold for approach, and a
  stock `ISMilkAnimal` bound to the exact actor, cow and empty borrowed container.
  Each 100 ml step checks calf reserve, stress, ownership and capacity before
  execution, then verifies udder loss against container gain. Additive milk
  metadata lives in existing farm receipts and the version-1 animal document.
  Milk delivery tries Fresh food then Regular food with room. Urgent loads may
  be staged, still protected, in their exact Farming source. A saved expected
  destination allows reload to recognize a completed physical deposit without
  replaying milk or recreating missing containers. Outstanding milk receipts
  opt their own actor into the existing exact native-ID inventory snapshot,
  and hydration refills exclude these protected vessels even while empty.
  No animal position, health,
  production quantity, role, event or bridge protocol is changed by this feature.
- `SCProduction` owns finite base production orders through a small operation
  registry: `fell_trees`, `saw_planks`, `dig_graves` and `bury_bodies`. Each
  operation is a descriptor plus an adapter; `SCBaseLife` owns the persisted
  schema (`base.production`, its own version, unknown operations quarantined
  and re-emitted unchanged). Every effect comes from the real vanilla timed
  action queued through the `SCNativeWorkActions` family (`ISChopTreeAction`,
  `ISHandcraftAction` with the pinned `SawLogs` inputs, `ISEmptyGraves` through
  a companion build action, `ISBuryCorpse`, `ISFillGrave`); progress counts
  only after the post-condition is re-proved in the world (tree gone, exactly
  the new planks, both grave halves, body removed and grave count raised,
  grave filled). Sawing retains a bounded actor receipt containing the order,
  input identity and pre-action plank count; completed effects are reconciled
  before cancellation and after restore, while cargo markers make adoption
  idempotent. Burial claims both its exact body and grave and commits one
  outcome per target; its bounded pass skips open graves with no eligible body
  and automatic digging admits only sites near one. A chop watchdog enables vanilla's own 1500 ms `ChopTree`
  event emulation only after native events are disproved for the session, and
  disables it on the first native hit. Scans are resumable and square-budgeted,
  candidates back off and exhaust, loud work refuses visible threats, rest and
  action time are capped, and blocked orders re-check on a 30-second cadence.
  The native facade's pacing pause and busy/visual rejections are waits: they
  never cool down or exhaust a work target. Lumber areas may lie in a bounded
  reach band (`productionLumberReach`, 30 tiles) around the camp-area union.
  A new `fell_trees` order treats all valid Lumber areas as a pool: the selector
  counts visible standing trees, subtracts unfinished tree commitments, and uses
  stable zone ids to break ties before persisting the chosen zone on the order.
  `SCBaseLife.admitsWork` admits that band only for intents marked
  `workReach` (felling and lumber-area gathering), `SCNavigation`/`SCWorkRoutes`
  use it for every camp-work admission site, and `SCBaseWork` lets only lumber
  jobs continue there; outside the camp no new tree is started at night.
  Felled logs stay vanilla world items and are moved by linked gathering
  children over the lumber zone. Each child remains capped at 100; overflow is
  persisted on the production order and split into later children without lost
  demand. Production lifecycle/progress/grave/cargo mutations share the same
  monotonic scheduled-save consistency barrier as gathering receipts. Burial ceremonies add one prayer or gallows line
  per grave, chosen by personality and mood.
- `SCWorkTransport` owns persistent work cargo receipts and the strong transfer
  boundary shared by gathering and ordinary base hauling. Exact transactional
  membership uses native `ItemContainer.contains()` independently of the
  routine 256-item AI scan budget and must agree with
  `InventoryItem.getContainer()`; capacity is fail-closed;
  delivery accounting is exactly once; save/restart reconstruction requires
  explicit detached proof; ambiguous or third-party ownership quarantines
  without copying. Reconstruction creates and journals the exact native object
  before insertion, so mutation-then-throw failures retain a cleanup/recovery
  anchor. Receipt actor identity is immutable history and is deliberately
  separate from the order's current worker list; only running orders require a
  live assignment. Storage withdrawals revalidate reserves at the synchronous
  commit boundary. Successful terminal receipts release native references
  immediately, while a failed marker removal enters a separately bounded,
  durable cleanup phase that pins the destination until resolved. Runtime
  native references are rebuilt from evidence and never enter the BaseLife save
  document.
- Private diaries are four modules. `SCDiaryText` is a pure, deterministic
  compiler: it selects a complete authored passage whose declared evidence
  holds, avoids repeating a recent meaning or structure, and renders literal
  tokens that may not contain control characters. It never reads game state or
  consumes RNG. `SCDiaryCatalog` holds the reviewed passages in four voices,
  each with its evidence prerequisites and a statement of what it asserts.
  `SCDiaryItem` owns the physical `LivingFellows.PrivateDiary` payload
  (`LF_Diary`, schema 1). Every entry is its own bounded string, because Build
  42.20.4 saves ModData strings with a signed 16-bit length. Appends are
  revision-checked, idempotent by entry id, and read back before success.
  `SCDiary` owns the world subsystem `diaries`: a one-time saved diarist
  decision and voice, a bounded inbox of verified experiences with durable
  source receipts, callback anchors, and style history. Owning subsystems
  report only verified outcomes: recruitment, `SCMedical`'s verified dressings
  with their real helper, the writer's own visible wounds and felt fever from
  `SCMedical.assess` (never hidden Knox state), `SCInfectionCrisis` knowledge
  paths and outcomes, grief-proven deaths, and the recorded shared escape.
  `SCDowntime` offers a `write_diary` activity (the verified human read pose)
  only when a truthful draft exists and the exact book and a pen are carried.
  The page commits only after that supervised action completes, the author,
  calendar day, candidate and exact book revision are rechecked, and the book
  accepts the append. Only then does controller state change and
  `SCDiary.contentRevision()` advance. Scheduled persistence binds that
  revision like the base work revision, so a page written mid-capture forces a
  fresh capture. Confirmed native death freezes the author after grief and
  before actor retirement. The book is never recreated and never written
  remotely, and it stays readable with no author record. `SCDiaryUI` is an
  item-bound, read-only, plain-text reader that asks for confirmation before
  opening a living author's diary.
- `SCVitals` observes native `BodyDamage`, moodles, XP, Knox state, hunger, thirst, and death. It persists native needs with the same bounded record but does not implement parallel health or infection. Its public CharacterStat readers are read-only. `SCVitalsTrace` is an off-by-default developer probe that reports a fixed stat vector plus `SystemDisabler.doCharacterStats`, rate-limited per actor and capped at 32 actors. Native environmental `STRESS` and `NICOTINE_WITHDRAWAL` are never aggregated into the persisted relationship `state.stress`; they are separate domains.
- `SCStableValue` holds the strict, budgeted value copy every save uses, plus the
  restore checks the subsystem documents share: `isFinite`, `denseArray` (keys
  exactly 1..n within optional bounds, reported through the caller's own
  `restoreFailure` wording) and `limit` (a configured size of zero or more).
  Base life, community, factions, the faction world, infection crises and the
  diary call these instead of keeping copies.
- Save owners publish a section descriptor through `SCSaveSections`. Its ordered schema records the field name, copy budget, diagnostic category and missing-field policy. The descriptor is also available when the executable adapter is absent, so a quarantined section retains its original copy budget and can be saved intact. Runtime resolves the current owner when preparing a save or restore.
- `SCPersistence` owns the world-scoped Global ModData key `SC_WorldV1` with document schema 3, strict path-aware values, pending transactional restores, and save preservation while actor creation is unavailable. Character replacement after player death therefore keeps companions, factions, bases, and community state. Restore first copies and validates the complete envelope without publishing state. An envelope that cannot be copied exactly, or has malformed required buckets, blocks restore/save and leaves the original world document untouched. Copyable but schema-invalid actor and subsystem values are quarantined, never activated, and re-emitted unchanged on the next valid save; `tradeRecovery` uses the same canonical save/restore/retry owner definition rather than a separate retry map. Scheduled saves stage subsystem exports, resumable strict copies and resumable actor inventories in 0.75 ms background slices on a fixed 50 ms background pulse, verify each actor's exact inventory/equipment identity sequence before and after capture, then synchronously revalidate the complete registry lifecycle, all active ownership sequences, actor and virtual vehicle state, and trade-recovery state immediately before the one atomic publication. Inventory walks re-read live list sizes between resumable slices. Churn retries twice; an owner whose inventory moved between its capture and the commit barrier is recaptured alone within the same retry budget, its staged copy replaced, and the complete barrier repeated. A 20-second live-work deadline, extended by pause or stall gaps up to a two-minute hard cap, preserves the prior document on expiry and delays the next attempt by five seconds. `OnSave` cancels staging and performs the existing fresh synchronous atomic capture. Deterministic provider failures use bounded backoff and terminal quarantine with explicit manual retry. A record quarantined after unverified native removal is excluded from runtime work and saved from its last verified stable snapshot instead of recapturing the uncertain actor.
- `SCInfectionCrisis` owns one crisis per bitten or infected survivor. Everyone
  within `crisisGatherRadius` of the subject participates while the crisis is
  `deliberating`, which is why one bite occupies the whole camp; when the
  deliberation timer expires the companions vote for themselves. Only the subject
  keeps crisis behaviour afterwards, and only until the outcome is *carried out*:
  `outcomeCompletedAt` is what releases it, set when the subject reaches
  quarantine or leaves the base, and set anyway after `crisisOutcomeTimeoutMs`
  so an unreachable destination can never hold a companion for the session. The
  player may re-decide a resolved crisis, and `Crisis.release` closes it and
  lifts the restriction; `watch` does not, because `SCBaseLife` refuses base jobs
  under every restriction it owns (`watch`, `quarantine`, `exiled`). Exile is a
  durable restriction rather than a walk: `SCCommands.effective` holds an exiled
  survivor where they went while the stored order stays untouched, so release
  restores it. An authorized irreversible act is the only final state, and
  `enterTerminal` is the single transition into it -- it clears the operational
  authorization (keeping `finalAuthorizedAt` as history) and compacts the
  finished record, because restore refuses an authorization that no longer
  matches a live outcome. Infection level is the native infection clock, not
  `getApparentInfectionLevel()` -- that is `max(zombie fever, zombie infection,
  food sickness)`, so food poisoning used to read as Knox progress.
- The crisis document is bounded by construction. Records, participants,
  evidence, observations and history each have a configured limit, and
  `Crisis.documentBudget()` derives the export/restore copy budget from exactly
  those limits, with `SCPersistence` deriving its envelope allowance from the
  same number. Observations are pruned by age and count every pulse, keeping the
  actors the current rotating scan window touched and every crisis subject. A
  budget the schema can outgrow is not a lost crisis: the subsystem export
  fails, and a failed subsystem export aborts the whole save transaction. Each
  local character carries its own identity (`player:<token>` in that character's
  mod data); when it changes, records under the shared `player:local` identity
  are retired to `player:local#<generation>` and the observation baseline drops,
  so a replacement character never inherits the predecessor's episode.
- Navigation recovery is anchored. `stuckAttempts` climbs a ladder
  (stop-and-replan, lateral clearance, terminal hold) and is cleared only once
  the actor has left `navigationRecoveryProgressDistance` from where the
  episode began -- motion alone is not progress, because collision jitter in a
  thicket is motion and used to reset the ladder every frame. The tree reads
  the route search depends on are memoised per `Topology.withReadBatch` slice
  and the eight-square tree clearance is cached with
  `navigationClearanceCacheMs`, the same way vehicle clearance always was;
  without them a woodland search re-read the same squares dozens of times per
  slice and spanned many frames before the first step.
- `SCTrade` owns item transfer authorization and a durable per-item recovery journal. Native reconstruction progresses through `original`, `building`, and `verified`: the factory-created object is journaled before inventory insertion, every generated identity receives a build marker before optional native-ID reads, and `SCPersistence` recaptures the completed root and weapon parts before publication. Recovery closes only after the exact item is compensated to its intended source and both list membership and `InventoryItem.getContainer()` agree. A destination-held half trade, an unlocated partial reconstruction, or absence without persisted detached proof remains unresolved rather than becoming a successful rollback or a copied item. Death rewrites referenced live actors to terminal `retired` descriptors before registry release. Active retries use bounded backoff and a persisted rotating cursor; a restored runtime gets a fresh availability window for asynchronously spawned owners. Quarantined records consume no automatic scheduler work, block neither unrelated factions nor unmarked items, and expire under a separate age/count cap so terminal evidence cannot exhaust the live recovery journal forever. Folk choices and companion exchanges (since 0.27.452) share one exact-item step: distinct exact objects on both sides, a durable snapshot of each before any inventory changes, and a recheck of the live actor inside the transaction. Their recovery records never quarantine and wait for a dormant owner. A companion exchange is keyed `companion:<id>`, needs no faction, and is labelled `exchangeKind = "companion"` so it is never reported as a Folk return. A companion's item leaves them only without a favourite flag, a live custody mark (`SCCustody.anyLive`) or a chore reservation, on top of the trade custody view.
- `SCVehicle` owns a capacity-aware passenger manifest, assigns only installed non-driver seats, revalidates a changed seat map before entry, and leaves overflow followers active in a bounded wait state. It exposes a non-mutating seat preflight and prefers verified native seating. A virtual-seat fallback is permitted only after native rejection or a verified native rollback; it stores a stable record for later restoration beside the vehicle. Native entry is never described as atomically reversible. Passenger firearm authorization additionally requires a ranged doctrine, an open or broken side window, a doctrine-specific speed ceiling, and a shared vehicle firing cadence.
- `SCDriving` is the base for companion driving; nothing calls it on its own yet. Only `SCVehicle.boardDriver` hands a companion seat 0, through the same verified boarding transaction, and never in multiplayer or with the player or any other non-companion aboard; the follower path still refuses seat 0. The bridge's `SCCompanionDriver` then writes the car's own `CarController.clientControls` (steering, gas, brake) just before the seated companion's vanilla in-vehicle update, so the engine, gears, physics and crash damage stay the game's. `SCDriveControl` holds cruise to a low-speed band (25 km/h ceiling) and leaves no pedal down at rest, because Build 42 forces game speed to 1x while a pedal is pressed. `SCLaneScan` checks three rays ahead of the bumper (both body edges and the middle) for cars, trees, solid objects, walls between squares, people and unloaded squares, and the driver brakes for the nearest hit inside its stopping distance. Death, removal, bridge disable and leaving the seat all release the wheel and park the car. With a route (`SC.Driving.followRoute`, the expedition planner's points), `SCRoadFollower` steers by pure pursuit in the right-hand lane and gets past a wreck by sliding its line sideways: it checks car-wide strips parallel to the road with the lane scan, takes the nearest clear offset, and slides back once the lane alongside and ahead is clear. With no clear offset it stops and reports `blocked`. `SCTurnAround` turns the car round in at most nine forward and reverse legs at full lock, ending each leg near an obstacle, on a stall or on a timer, and flips the reverse wheel once if reversing turns the car the wrong way; afterwards the car can drive the same route back. Zombies are not obstacles to a companion's car: the scans ignore them, and any zombie the moving car touches (`BaseVehicle.isCollided`) dies through the game's own `Kill`, credited to the driver. People and animals still stop it.
- Managed `SC.Driving.drive` jobs poll every 250 ms under the supervisor's `drive` travel owner. Ordinary decisions preserve the driver's seat while moving, blocked, turning, or parked after arrival/failure; medical emergencies, urgent needs, faction emergencies and physical player orders park and release it. Ambient combat pressure preserves a healthy driver's seat. A real player boarding, death, actor removal, and runtime teardown also release native controls. After five seconds blocked, the job adds a world-position avoidance circle of radius 12 and replans, at most three times and with at most eight circles. A replacement route pointing behind a stopped car starts with a turn toward that route. If the source is inside its avoidance circle, its first connector may leave along a bounded outward leg; the goal and later roads still obey all circles. Jobs are runtime-only: loading a saved native driver restores it on foot at the loaded car's driver door, or its saved position when the car is unloaded, without resuming a drive.
  When the nearest source projection is covered by an avoidance, `SCRoadRouter` tries at most 64 short re-entry connectors on that same street, up to 12 tiles long. Both the connector and graph route retain every avoidance check; the destination is never moved. Explicit narrow connector points prevent right-lane offset during re-entry. Driving outcomes preserve the source, blocker and specific native routing reason after native controls are released.
- Managed arrival requires the actual car to be within six tiles of the requested goal on the correct floor. Public manual driving commands cannot override a managed job before release; verified actor retirement clears its result.
- Driver restore reads Build 42's vehicle Set through an indexed collection copy. After the actor commits on foot, `SCVehicle` returns the loaded car's exact ignition key to its former driver and verifies both container ownership and the empty ignition before requesting a save. Failed moves compensate the same item; bounded retries preserve unresolved ownership and block companion saves or retirement until it is settled. Unloaded cars keep the saved-position fallback.
- `SCAllegiance` is the pure, direction-sensitive relationship policy for party,
  faction, neutral, and hostile actors. `SCFactions` alone resolves mutable
  registry/group facts and retains the public relationship facade.
- `SCFactions` names no Strange Folk encounter. It keeps what every story
  shares (header, anchor and spawn, captives, member posts, the animal ledger,
  mail targets) and asks the rest of the encounter: each module publishes
  `storyRules`, found by `SC.Oddballs.storyRules` through the encounter's
  definition, and the registry lists the site fields its own site builders add
  (`SC.Oddballs.siteFields`, with copy budget, required and position flags).
  - On creation: `acceptSite(site, definition, kit)` checks the live
    placement; the site fields are copied by the registry's list plus each
    module's `siteFields`.
  - On restore: `upgrade(story, group, kit)` brings an older save up to date,
    then `siteKind`, `claims` and `validate(story, storyPath, kit)` check it.
    The kit lends the restore's own failure, position, list, opening and
    animal-post helpers, so paths and wording stay the restore's. A field one
    module claims is refused on any other story; a check that throws refuses
    the restore.
  - In play: `memberDeparted`, `keepsAfterDeath`, `takingAllowed` and
    `shoplifted` answer faction questions through one guarded `storyHook`;
    a missing or throwing answer means the faction default. A loose animal
    hurt by the player or a companion goes to `SC.Oddballs.wildAnimalHurt`,
    which modules answer with `onWildAnimalHurt`; named animals are checked
    with `SC.Oddballs.isProtectedAnimal`.
  A story whose module is not loaded gets only the shared behaviour. A new
  encounter adds its rules and fields to its own module or the registry, not
  to `SCFactions`.
- `SCOddballKit` holds the small helpers the encounter modules share: the
  member's actor (`actor` valid, `livingActor`, `recordActor` as stored),
  `seenWithin`, `story`, `itemOfType` and `itemWhere`, `nextLine`,
  `lineText`, `number` and `ageHours`. Each module keeps a one-line wrapper
  under its old name that calls the kit when it runs, so load order does not
  matter and a module that needs a different rule keeps its own version.
- `SCThreatSet` owns bounded threat de-duplication, emergency-first retention,
  deterministic ranking, posture/fence subsets, and overflow accounting.
  `SCPerceptionScan` owns the cached horizontal/vertical frontier, persistent
  cursors, job creation, origin rebasing, and scan-budget description. Protocol
  8 copies a coherent flat actor/x/y/z zombie snapshot on the main thread every
  250 ms; all numeric raw-table values are normalized to Kahlua Lua numbers,
  and malformed output, overflow above 8192 or bridge failure falls back to the
  bounded Lua producer without publishing partial negative evidence. Snapshot
  cadence is separate from the identity revision used for negative evidence, so
  stable large rosters can finish their observer scan while a latest-position
  spatial validation catches actors that move into range. Fallback negative
  native-roster evidence requires matching complete identity passes and is
  invalidated by count changes, incoherent passes, or same-count identity churn.
  `SCSenses` alone resolves live sight, hearing, world squares, and publishes
  snapshots.
- `SCSpawn` performs bounded, loaded-square, unseen, collision, occupancy, and nearby-zombie validation.
- `SCNeeds` samples positive native hunger/thirst deltas and rebates half while preserving every negative vanilla food/drink effect. It selects only conservative safe food and clean water, and dispatches the real Build 42 eat, bottle-drink, or water-source timed action. Its narration observes native hunger, thirst, and fatigue in three severity bands, queues only upward threshold crossings, clears stale pending lines when the need improves, and defers speech during danger or cooldowns. It changes no stat or decision.
- `SCLogistics` inventories the companion recursively and requests one missing construction item at a time from `SCEncounter`'s reserved camp-storage boundary: marked base storage inside the base (never memorial storage, never below its reserve) and player-opened containers away from it. Unknown world containers and unmarked containers inside the base are never considered camp storage. Literature and farming supplies are distinct loadout/storage classes: unprotected books and magazines are proactively deposited only into an in-range marked `literature` container, while seed, farm tools, compost, water cans, and crop treatments are proactively deposited only into marked `farming` storage. Without a matching destination they remain carried; the ordinary overload path may still use its established safe fallbacks.
- `SCPathSearch` owns the resumable A* heap, search jobs, deterministic ties,
  bounded expansion, path reconstruction, and failure classification behind a
  world adapter. `SCNavTraffic` owns group-passage queues, stable waiter order,
  choke-corridor and next-step reservations, leases, expiry, and cancellation;
  it admits movement but never issues it. `SCNavTraversal` owns shared object
  reservations plus the door, window, empty-frame, fence, approach-alignment,
  and owned-door-close state machines; native requests still pass through the
  existing gameplay movement boundary. `SCNavigation` retains geometry/cost
  policy, bounded outdoor egress, movement ownership, stair choke reservations,
  blind-corner observation, and a 64-square loop-erased indoor entry trail. Its
  separately bounded exterior search is refreshed on a cooldown and never scans
  unloaded world data without a node/radius cap. Tree trunk squares are
  non-passable detours; neighbouring tree clearance is costly, while cuttable
  bushes remain expensive but legal terrain. Full-square/moved/wall thumpables, directional
  stairs/slopes, actor crowds, safehouse boundaries, and native collision
  evidence are classified independently. Failed directed edges expire from a
  per-actor blacklist; blocker diagnostics retain type, object, square, actor
  state, and recovery result.
- Window admission is shared by planning and execution. Ordinary latches open
  from indoors; permanent/custom locks remain protected. Automatic smashing
  requires an active attack or a reachable imminent hostile. Elevated crossings
  require supported clear landings, a usable return edge and a bounded onward
  path excluding the crossed window. Cross-floor proof terminates at a verified
  stair approach. Repeated out-and-back crossings or thirty seconds without
  onward progress hold the outward edge for two minutes while permitting inward
  recovery. Each native companion consumes its own exact-object, exact-side,
  single-use permission, expiring after 500 ms. Every native window/frame climb
  overload and smash entry checks this permission, including engine pathfinding;
  ordinary players and engine player/camera lists are unchanged.
- `SCSenses` records close threats by cardinal sector. `SCCombat` combines those sectors with immediate range, wounds, endurance, weapon readiness, and nearby healthy support; a hold/recovery threshold prevents attack-retreat oscillation. Its overrun result also carries the deterministic dominant positive cause, with categorical immediate/sector/stamina hazards taking precedence and support excluded because it only lowers risk. On the transition into an autonomous overrun, `SCBanter` may voice that exact cause through the companion's personality register under long actor and party cooldowns; speech probability never affects the decision, and a spoken refusal retains the ordinary combat bark's hearing/world-sound consequence. A player-persistent, team-wide Rules of Engagement doctrine selects Stealth, Close Defense, Ranged Support, or Weapons Free without bypassing retreat or friendly-fire gates. Safe break-contact decisions may alternate a bounded shove or covering shot with movement.
- Fights between people run in `SCFactionBehavior` (`hostile`) for companions, camps, households and add-on groups alike. A melee or shove blow vetoed by `SCCombat.friendlyFireBlocked` is not just held (since 0.27.472): `blockedBlowAtPerson` shoves a person fighting this fighter, or within 0.8 m of it, when a bare-handed shove is clear, else walks to `SCCombat.clearSwingSpot`, else steps back with `SCCombat.makeRoom`, else steps back to the make-room distance straight or 45 or 90 degrees off (`backOff`, checked with `SCCombat.safePosition`), and waits out the make-room hold before closing again, else holds. Both are judged against the same allies as the veto (`laneAllies`: the group, or the player and every companion). Gun shots still hold. Two fighters at the same person, each in the other's blow, break the tie by id: the higher id holds its place up to 1.5 s (`friendly_lane_pair_wait`, once per pairing, renewed after 3 s) while the other goes the usual way; each fighter records whom it is at (`state.engaged`) so a partner can tell. A step back to make room records its end, and the room hold walks it there (`friendly_lane_room_step`) instead of stopping half way.
- Melee against a person on a zombie body (another mod's NPC, Bandits, A-Life) uses the zombie fight's own exchange (since 0.27.474): the body moves, staggers, falls and is struck as a zombie's does. `SCFactionBehavior` (`bodyMelee`) still owns who is hostile, pursuit, the leash, retreat and whom a blow must not catch. It asks `SCCombat.planBodyExchange` what to do, checks the lane for the planned blow with its own allies, then calls `SCCombat.actBodyExchange`. The plan reads the body through `SCZombieFacts.personBody` (body facts without the zombie targeting rules; `get` still answers ABSENT for such a body), collects the ordinary offers (`Offer.unarmedContact`, `floorFinisher`, `melee`, `strikeBarriers`, `recovery`), and runs the ordinary executor. Only action types with `bodyExchange` in `SCCombatActionTypes` belong to it; anything else (approach, kite, retreat, guns) returns nil and the caller walks. Differences for a person: the swing band ends at the weapon's stance unless the person is coming on, since one may stand at the outer edge where every blow falls short; the floor finisher ignores nearby walkers; guard posts don't apply. Inside the weapon's native minimum reach plus 0.05 m a person who isn't striking, or was shoved within 2.5 s, is stepped out from (`zombie_body_step_back`, checked with `SCCombatSquad.safePosition`), because the engine turns that swing into a bare-handed shove, which staggers a zombie body without moving it. Persons on player bodies keep the plain swing-or-shove in `hostile`.
- A blow lands about 0.4 s after it starts. `SCCombat.leavesReach` (the friend-motion lead: 0.4 s ahead, at most 0.8 m) keeps a fighter from swinging at a body that will be out of reach by then, in zombie fights (melee offer, solo footwork, the quick strike, the retreat counter) and against persons (`hostile_leaving_reach`); one mid-attack counts as standing. Such a body is followed past the stance: in fights with persons without a stopping distance, in zombie fights to `SCCombat.followDistance` (well inside the weapon's minimum). `combatMinimumDistance` also bounds the length of each step, so a stopping distance just short of the body slows the follower to the body's own pace. A blow from 0.7 m still misses one walking at 1.25 m/s, so `SCCombat.shoveStops` offers a shove when that will still reach (`friendlyFireShoveRange`, judged `friendlyFireShoveLeadMs` = 0.2 s ahead): it staggers the body where it stands, and the next move is a blow. `state.bodyShove` keeps a second shove at the same body 2.5 s away (`shovedLately`). The last stand and a friend's rescue swing anyway.
- `SCCombat.holdNativeAttack` releases a swing whose recorded target is gone after 600 ms. Fights with persons record theirs with `SCCombat.noteStrike`.
- `SCNet` is an inert future authority boundary; multiplayer fails closed.

Gameplay modules use `SC.Actor.setMovement(actor, mode, intent)`. The adapter normalizes jog/run, derives vectors from `nextSquare`/`targetSquare`, routes engine paths, and dispatches equip/reload/combat/window/vehicle/medical/downtime intents. Cosmetic human timed actions are effect-free; their caller owns inventory/body mutation and proceeds only after the native timed action starts. This avoids applying vanilla effects twice.

## Native actor-provider hard gate

Medical bulk facts keep four fields per part: native `BodyPart`, index, flags,
and name. Protocol 34 adds stitch (4096) and splint (8192) bits before filtering
empty parts; hidden bite, scratch, cut, deep-wound and stitch timers supplement
their masked booleans. Lua validates protocol and the 16383 flag ceiling before
using the bulk capture, otherwise it assesses parts directly. Display rows are
separate from active injury counters. Native attachment removal shares the
patient claim and contact/safety checks with ordinary care; a committed removal
retains its redressing and material-return obligations rather than replaying it.

`SCMedicalProcedures` selects bullet and glass removal, burn cleaning and local
wound disinfection in the shared clinical priority order. It validates exact
permitted supplies before uncovering a part, verifies native changes before
debiting supplies, and publishes irreversible proof to `SCMedicalMaintenance`.
The shared receipt owns unfinished consumption, returned coverings and fresh
redressing. Recovery cannot repeat surgery; ambiguous consumption is quarantined.
Bounded recovery metadata and dose times survive the ordinary saved care
document. Reloaded unknown native handles become quarantined evidence while
safe redressing and basic care remain available. Medical approach goals account
for the patient's actual position and the native arrival allowance, so an
arrival can reach the existing exact contact range without changing navigation
or relaxing wall checks.
Disinfection requires exhausted native alcohol and at least two game hours since
the last verified dose. It does not diagnose or treat Knox infection.

Stitching is another claimed procedure between disinfection and ordinary
dressing. It reserves a fresh covering and an exact suture needle or thread use
before uncovering the wound, preserves native pain/time/infection/XP requests,
and retains irreversible proof through return/debit/redress recovery. A nearby
free companion with at least two more First Aid levels can provide care outside
camp. Decision polls that healthy helper's medical owner and gives the patient
a scoped hold which yields immediately to danger or urgent bleeding.

Surgical XP uses native `XP.AddXP(perk, amount, true, true, false, false)`:
the shorter player wrapper rejects nonlocal companions. The native overload
retains vanilla multipliers without changing actor identity. Irreversible proof
is published before the one XP attempt, so recovery never awards it again.
Skill capture includes unseen positive native XP below the first level;
restoration applies the saved remainder with multipliers disabled.

`SCMedicalMedicines` selects whole-body painkiller/antibiotic care without a fake
body part. It uses the same Medical patient claim, contact and safety controller;
its bounded optional care ledger records daily limits and exact uncertain native
outcomes. Native active and lingering effects prevent repeat doses. Only local
wound infection qualifies for antibiotics; normal food selection excludes them.
`SCMedicalSupplies` observes permitted camp stock in bounded slices and rechecks
its complete bounded source set at dose commit. Scarce antibiotics reserve care
for the worst eligible local infection. Unknown stock or native effects fail
closed. The shared saved care budget is 512 values at depth 4, schema 3.

`SCMedicKit` stocks two clean dressings, painkillers and a stitching set, retaining
exact loose essentials as well as kit contents. Compatible removal tools and
available disinfectant/antibiotics are sought without changing storage categories.
Optional missing items do not starve later kit needs. Only an owned Medic-kit
container loan can permit use of its own unloaned contents; item loans, foreign
containers and favorite/manual protections remain enforced.

`SCMedicalVisits` schedules one camp job per patient, independent of the assigned
medic. Its scoped patient hold applies only during an owned, safe approach or
treatment and never replaces the player's care hold. Current danger releases it.
A bounded lease sweep runs independently of the camp audit's family cursor; an
unavailable medic yields the same job to the patient after the waiting lease.
Camp departure ends elective visits while committed medical obligations survive
for safe recovery. Ordinary squad membership does not replace the existing
expedition care-group boundary.

Personal and camp dressing washing share exact-input and fluid policy in
`SCBandageWash`. Stock `ISWashClothing` and `CleanBandage` handcraft effects own
the transformation. Camp `wash_dressings` receipts track up to eight native
identities, move ownership only to verified replacements, and revalidate Medical
storage at deposit. A wash receipt may exempt only its own dirty input from its
reservation; personal, loan and other subsystem protections still apply.

`SCLauncher` starts `SCBootstrap` before delegating to the unmodified `MainScreenState.main`. `SCExposure` publishes the versioned `SCBridge` API and the otherwise-unexposed, version-pinned `zombie.AttackType` enum into Kahlua; readiness requires `SHOVE`, `STOMP`, `SHOT`, and `MELEE_SWING`, so Lua never guesses an attack type. `SCBridge` only creates the original final `SCNativeCompanion extends IsoPlayer` class in single-player with no split-screen and no occupied extra local-player slots. Lua requests creation asynchronously: a daemon performs only the queue hand-off, then Project Zomboid constructs the actor on its next main-loop pass after the originating `LuaJavaInvoker` frame has unwound. This is required because the stock `IsoPlayer` constructor synchronously fires `OnCreateLivingCharacter`, and re-entering Kahlua from the exposed bridge call can corrupt Build 42.20.4's pooled return-value state. The actor constructor sets NPC mode and reserved internal index 3 but never writes the static player array or singleton.

Protocol 8 also exposes three main-thread-only bulk readers. `captureItemFacts` copies scalar item/Food/drainable/key/weapon/magazine state into one reused Kahlua table while graph-shaped ModData, fluids, visuals, parts and nested inventories remain under Lua validation. `fillEdgeFacts` batches version-pinned square and barrier facts while Lua retains safehouse, key, capability, reservation, hazard and cost policy. `fillZombieSnapshot` publishes the coherent roster described above. Java normalizes every raw numeric table value to `Double`, and Lua validates the complete expected type contract before accepting item or zombie bulk output. All three fail closed into the existing Lua paths; no Kahlua table or game object crosses to a worker thread. Successful Java methods are cached by Java metatable and name only for the active bootstrap generation, while synchronous decision read batches reuse positions/squares only until that callback returns.

Creation requires a loaded square plus native BodyDamage, Moodles, XP, emitter, and HumanVisual. The `IsoPlayer` subtype supplies those native human components, but its local-player update controller is never entered. The sole exception is a synchronous, `volatile` wall-climb outcome context: `isLocalPlayer()` is true only while `ClimbOverWallState.setParams()` rolls vanilla success/struggle/fail, is cleared in `finally`, and never publishes the actor into a player slot, singleton, camera, or local update controller. Every inherited `triggerContextualAction` overload is overridden to refuse the local player's `ContextualAction` hook, whose stock handlers resolve `getSpecificPlayer(getIndex())` and would queue the player's timed actions; companion climbs call `climbOverFence`, `climbThroughWindow` and the wall entry directly, and only while the stock action graph can consume the climb event. During construction, the bridge snapshots and temporarily clears only the `OnCreateLivingCharacter` callback list, then restores the identical references and order before proceeding; this prevents third-party player hooks from entering Kahlua inside the NPC constructor. Version-pinned reflective calls invoke `IsoGameCharacter.updateInternal`, `IsoPlayer.updateWhileInVehicle`, and `IsoPlayer.checkActionGroup`; bridge readiness validates all three exact signatures before any spawn. Java snapshots all four static player slots, `numPlayers`, the singleton, and the camera character across every update and recovery. Recruited companions can be reattached to a verified loaded square after chunk unload, while neutral unloaded encounters retire normally. Any other mutation or native failure freezes the companion and latches a diagnostic. World removal is postcondition-verified, and failed cleanup retains strong bridge/Lua ownership plus retry evidence. A restored companion is constructed undressed -- the survivor factory only makes clothed survivors, and `IsoPlayer`'s constructor dresses them before anything else runs -- so the only clothes it is ever seen in are the saved ones Lua applies immediately afterwards; a newly created companion keeps the factory outfit. The actor is additionally scene-culled until the mod has finished restoring it, which is best-effort: `setInvisible` drives alarms and the stats panel rather than rendering, and the hide is a deadline the actor's own update lifts after four seconds whatever Lua does. Strange Folk encounters that must go unnoticed by zombies cannot use `setZombiesDontAttack`, which Build 42 forces off for any character without the cheat capability; `SCBridge.setStoryZombieIgnored` sets a private flag that only the actor's `isZombiesDontAttack` override reads, clears it when ownership ends, and Lua trusts it only after reading the getter back. When the player turns on recruit protection in Mod Options, the actor's `Hit`, `helmetFall` and `addBlood` overrides veto the primary local player's weapon hits on a current ally that Lua marks `SC_PlayerAttackProtected`; the last two recognise that player's swing by its native hit list, because `CombatManager` bloodies a target and may knock its helmet off before calling `Hit`. A per-actor comfort controller applies the cough/sneeze and ordinary-cold options to the native `BodyDamage` around each update. Construction replaces the stock XP with `SCCompanionXP` and copies its state. Stock code credits its four short awards (`AddXP(perk, amount)`, the two `noMultiplier` forms and `AddXPHaloText`) only to a local player, which dropped a companion's combat and work XP. The overrides pass each to the full award with the local-player arguments and no halo text, and defer to stock while the actor is disabled. The class checks those exact overridable descriptors by reflection first; a mismatch keeps the stock XP and names the reason on Support instead of failing the bridge. Lua reads bridge protocol `42.22-isocompanion-44` from `SC.Identity` and rejects stale loaders.

In 42.23 a new dressing can trigger two requests for the same hidden clothing model in one bandage update. On an LF companion, the second request is suppressed only when both models are consecutive fresh additions of the same type in that update. The first must already be worn. The second must still be loose at the end of the same inventory. Existing clothing, other limbs and medical supplies stay in place. The guard does no inventory search on an idle update.

`SCRescueGround` normally observes the opening above a top stair for one update. If the helper first reaches the exact high edge, the game can still report the upper floor on the first stride into the opening. Permit that extra observation only on the same verified stair, with forward progress and a falling projection. Keep the initial time limit and the patient’s position. The next update must place the helper on a real tread. The opening cannot host a release or a save position.

During a carry, the bridge checks flat positions the patient actually occupied. A temporary obstruction can prevent release while a verified seat still identifies a save destination. Only the immediate and scheduled world saves can request that fallback from the same active pair or its matching interruption. The ordinary snapshot and the live last stable position stay separate. A changed stair run, lost ownership or missing seat proof still prevents the save.

The ordinary pending record holds the current inventory, care and order together. A blocked square leaves restoration waiting without spending the retry budget. A second check on the hidden actor verifies the exact floor, a clear sweep and room for the seated pose, including the hands and heels. This also applies when a story resident wakes.

`SCViewControl` implements bounded Peek and Watch tiers without changing camera ownership. The rebindable hold action follows the selected roster companion; the context-menu Watch action latches a validated companion until Stop watching, target loss, floor/range failure, or teardown. The central frame tick eases `IsoCamera.cameras[0].deferedX/deferedY` toward that actor through `SCBridge.setViewOffset` and back to zero on release. Both Lua and Java enforce a sixteen-tile radial bound, and Lua requires the same floor. The bridge rejects non-finite coordinates and writes only the deferred offsets, leaving player slots, the singleton, camera character and the independent `rightClickX/Y` aim lean untouched. Build 42.20.4's current `PlayerCamera.center()` assigns `offX/tOffX` together, so its apparent `/15` update does not ease this surface; smoothing is intentionally owned by Lua and uses real elapsed time.

`SCSteering` is the paired cursor-control tier and adds no native API. Its rebindable hold action converts the mouse position to loaded ground on the selected actor's floor, acquires `player_control/steer` through `SCActionSupervisor` at `PLAYER` priority, and refreshes the ordinary `SC.Actor.setMovement` path with a bounded native movement target. It never calls `MoveForward` or `setCompanionMovementTarget` directly. Work/travel owners may be preempted through their rollback, protected native activity may refuse acquisition, and `COMBAT_RESCUE`/`SURVIVAL` owners preempt steering. The cancellation callback stops the old movement vector before a new owner is admitted; stale-token detection deliberately does not stop the newer owner.

WP-D remains inside existing command and combat boundaries. Guard Here passes the immutable clicked-square payload into the established Guard order and patrol radius. Positive and negative zombie designations are transient live-object instructions on command state: `SCCombat.scoreTargets` applies a bounded signed score before its ordinary stable sort, while an attacker already in immediate danger range overrides the negative instruction and live LOS validation, doctrine admission, viable target/action selection and overrun assessment remain later mandatory gates. Designations expire after twelve seconds and are never exported or persisted. A new player-requested focus that reaches an overrun refusal requests the reliable speech path without changing the deterministic decision.

WP-E extends that same transient designation rather than creating an obedience mode. Relationship trust/bond contributes a bounded overrun-threshold term only for a player-requested target. Repeating Focus on the same target within four seconds creates one push episode, spends persistent morale/stress once, and adds a second relationship-derived bounded term. Both positive terms clamp away when there is no escape or no healthy support. A verified pushed kill improves bond; health lost during the episode reduces trust and records the injury. Extra clicks renew the same serial and cannot charge or credit it twice. All combat arithmetic stays deterministic.

Player-assigned objectives reuse the existing `commands.objectives` persistence bucket. The active assignment is marked `assignedByPlayer`; an existing self-chosen active goal moves to the additive `personal` slot and is restored when the assignment completes. The right-click menu derives its choices from `SCObjectives`, and all progress, bonuses and completion continue through the established objective paths.

The native subtype also mirrors aiming into Build 42's authoritative NPC `AIComponent` and owns `DeltaX`/`DeltaY` only for explicit tactical movement. This selects the stock IsoPlayer backward/diagonal/side-step animation blends without entering the local input controller. Every short manual step first calls the subtype's door-aware `PolygonalMap2.lineClearCollide` bridge; engine pathing remains authoritative when continuous geometry rejects the step. Lua enables tactical movement only for a collision-validated, flat, visible retreat edge and clears it before engine pathing, vegetation, doors, windows, stairs, or ordinary stop. Normal attack aiming remains independent.

The old raw-`IsoPlayer` provider remains disabled behind `experimentalNpcPlayerActor=false` as a non-production diagnostic fallback and is never enabled by the private installer.

## Camp pickup ownership

`SCPickupService` coordinates an existing camp resident and parked car through
`SCPickupJourney`, `SCDriving`, `SCVehicle` and `SCExpeditionCar`. The driver is
the sole remote journey actor. Nearby eligible Follow/Regroup companions retain
their ordinary orders and use temporary native seat reservations. The exact
primary player authorizes the passenger wheel lease only after boarding; the
empty wheel lease and visible companion view are released before that ride.

`SCViewSession` reserves the full pickup independently of its visible owner.
This blocks competing remote jobs while the passenger ride uses the primary
view. A cold camp query owns a native loader and permits primary-only pending
records only for declared camp candidates inside that owned map. Base Watch
pauses on dispatch, transfers through a verified living handoff, and resumes
with an eligible resident after the return. Zombie navigation remains native.

`SCPickupRadio` uses issued `SCRadioEndpoints` and the existing mounted-radio
registry. Native packet reception and an exact reply authorize each remote
instruction. The bridge runs the game's portable-player receiver for a nonlocal
camp companion using its actual equipped item; it preserves native weather,
distance, channel and volume checks without changing player slots or device
parents. An unlocked, normally powered camp EMMA receiver can relay locally to
the resident. Missing contact leaves accepted orders intact.

The schema-1 pickup journal stores stable driver/car ids, agreed points, seats
and a restart anchor. It restores native seats through ordinary on-foot recovery
and boarding. Returning cars must be stopped, empty, inside the original parking
area and natively saved. A typed pickup adapter verifies the exact request,
driver snapshot, reusable slot and attached car receipt at both acknowledgement
and cleanup. It shares the existing durable arrival transaction while preserving
the legacy Send Home document verifier.

## Prototype boundary

`bridge/src/prototype` and `bridge/src/test` are audit/test inputs, never release inputs. Production Java lives under `bridge/src/main`; the build verifies that the JAR contains only `livingfellows` classes and no compile stubs or `zombie/*` classes. The payload owns exactly one versioned bridge JAR and forbids loose `.class` files.

Add-ons on API 1.4 can name other mods' zombie-bodied NPCs with `lf.npcs.define` (`SCApiNpcDefinitions` binds them at the seal into `SCExternalNpcs`, the `addonNpcRecognition` role). A definition is a mod data key on the body, plus an optional hostile key that counts only when it is exactly `true`. `U.isExternalHuman` includes these bodies after Stay With Me, A-Life and Bandits, so they share the external-human path: `ZombieFacts` treats them as absent, Senses protects neutral ones and turns a visible hostile one into `externalThreat` (label `addon_npc`), Factions maps the hostile key to `externalHostile`, and native attacks refuse a non-hostile one (`addon_npc_target_not_hostile`). A neutral body that hits a party member (seen through `OnWeaponHitCharacter`, or on the one-second pulse through a party member's `getAttackedBy` within 2.5 m together with a new wound: scratch, cut, bite or deep wound. A health drop alone is not enough: zombie objects are pooled, so a bleeding member's stale `getAttackedBy` can point at a reused body) stays hostile to the party until no party member has seen it for 30 s. The module only reads mod data, keeps bounded weak tables (64 seen bodies a kind, 16 grudges), and keeps its definitions when an add-on is disabled. IsoPlayer-based NPCs are out of scope: LF scans read `getZombieList()` only.

Add-ons on API 1.0 add story starts with `lf.scenarios.define` (0.27.475). `SCApiScenarioDefinitions` copies a definition at file load (label up to 48 bytes, description up to 400, up to four people through `SCGroupDefinition.copyPerson`) and binds it at the seal into `SCScenarios`, where `SCPeopleSetup.validate` checks each person against the game's data.

For a supported new Solo game, `SCScenarioSetup` offers story previews beside the starting location. `SCScenarioUI` edits a choice that defaults to normal play. The menu reads declarations only. A draft belongs to one trip through setup. The engine must confirm world creation and initialization for the same start. The ordinary spawn stays with the game.

`SCScenarios.start` restores `LF_AddonsV1.scenario` through `SCApiSave.field`. A saved record wins, including an unanswered question. An unreadable record stays untouched. A new question requires an available story and a world without a Living Fellows document within one hour of its start. World age counts from seven in the morning, so the check subtracts the starting hour.

Once the world services and add-on scheduler are ready, `SCRuntime` calls `SCScenarioSetup.apply` before publishing `game.ready`. Only a question created on this start can take the setup answer. `SCScenarios.applySetup` matches the qualified story ID, active owner and preview details. `choose` checks the final companion limit. Normal play and ordinary stories write `none` or `chosen` immediately. An unavailable setup choice leaves the eligible question `waiting` for the in-world picker.

For a required `site`, the draft also pins the building, room and approach. The answer stays `waiting` through delivery of every `game.ready` listener. `SCStoryAdmission` waits out external pauses, owns one render listener and records the ordinary position on that player before leaving it. A distant building streams from its outdoor approach. With the world paused, `SCStorySites` inspects the loaded room rectangles in bounded steps. `SCStorySiteSafety` checks ownership, prior use, physical evidence and occupants. The survey connects the opening positions and a spare through the stairs to an exterior door. No survey clears, unlocks or prepares the building.

Only the approved room can receive the player. A final owner, key and limit check precedes the saved answer and `run`. Each site person has an assigned square, preserved across retries. A refused or interrupted check returns the player to the ordinary position before offering other choices. A cold load uses the player's `LivingFellowsStoryStart` marker and a waiting answer even if the owner is absent. The marker survives a failed return and is cleared on a completed return or committed opening.

The pulse brings one person at a time through `SC.People.spawn`. An ordinary story uses a clear square the player could walk to without opening anything (breadth-first, 6 squares, 160 at most, four zombie checks a try, 5 s between tries). Both paths follow `SCPeople`'s own saved receipt, so a reload never makes anyone twice. After 24 game hours the rest count as failed. `scenario.started` goes to the owner once. If the add-on is absent when arrivals settle, it gets the event when it returns. `FirstMeeting.wants` waits while `keepsVisitorAway`.

The add-on notebook (API 1.4) stores world entries in `LF_AddonsV1.quests`. `SCApiQuests` binds the field through `SCApiSave.field` and `SCRuntime` opens it before publishing `game.ready`. Its bounded array reader checks the envelope and copies rows separately, so a bad row is logged once and the rest load. A bad envelope is left untouched. `SCQuests` owns changes and limits and returns detached data. Creation and ending sequences keep the two sections of `SCUINotebook` ordered across reloads. Only active owners' entries are shown. A confirmed drop commits before `SCApiEvents` queues `quest.dropped` for its owner. Notebook thoughts share `SCAddonPlayer.think` with other add-on thoughts.

Author tools (0.27.477). `Host.guard` and `Host.guardOnce` hand every add-on callback to the meter `SCApiHealth` binds: runs, errors, and wall-clock time from the bridge's precise clock (`SCPerformance.preciseNowMs`). Over 2 ms is slow; the console names the first callback to cross that threshold three times. Save callbacks and failed callbacks aren't timed. The tally lives on the add-on's record for the session and is one line in the support report. For an error the meter names the place: the VM's trace gives the function and line, and `getFilenameOfClosure` the callback's file, of which only the name is logged. `SCApiHealth` also hands two lists to tools outside the API (`bindRows`): the Support page's add-ons (`SCUIAddonList`), where `Host.refusedAddons` keeps those Living Fellows turned away as a whole, and the debug menu's Folk and groups (`SCAddonDebug`).

`SCAddonDebug` only builds the menu and says the answers. The work is in the owners, and each checks `isDebugEnabled` itself (`debugSpawnEnabled` stays LF's own private switch): `SCOddballs.debugSpawnAddon` and `debugStartOver`, `SCFactions.debugSpawnAddonGroup` and `debugRemoveAddonGroup`, `SCAddonGroups.debugStartOver`, `SCScenarios.debugOffer`. A spawn skips the pool's timer, its limits and the days, never the once-per-world ledger, and the group starts undiscovered, so `folk.met` still comes from meeting them. Starting over removes the people through the same path as a missing add-on's (`removeAddonActors`, here also in plain sight), sends `person.left` with reason `departed`, and forgets the appearance; it refuses while someone from the group is with the player or a trade is open.

A downtime definition's `priority` is one of three words; `SCDowntime` alone holds their scores (14, 24, 39), chosen to stay under every need. For a follower out of breath, high counts as normal, so they rest first.

Since 0.27.476, `SCScenarioUI` is the window that asks (`SCScenarios.offer` and `choose` are its whole side of the model). It opens from the runtime's one-second task, which doesn't run in a paused world, so it follows the game's Survival Guide instead of lying under it. A full-screen `ISPanelJoypad` holds one `ISScrollingListBox` and one `ISButton` and takes every click, wheel turn and key; only the key for the game's menu passes (`isKeyConsumed`), and a gamepad's Start is handed to the game's own pause handler after the clock is set going, because in a paused game that handler only starts the clock. `prerender` pauses again after the game's menu has started the clock, but never while that menu is open: quitting from it needs a running clock. The answer takes a pick and then Begin. A changed list (an add-on switched off) is drawn again, and a save that refuses the answer closes the window until the next load. `UI.layout` is a pure function from rows, font and screen to rectangles. Text is wrapped by `UIFormat.wrap`, shared with the conversation window.

The optional Stay With Me adapter reads live body markers and the owner's client/server identity APIs. Its zombie-shaped companions remain neutral and protected even when foreign metadata suggests hostility. Native LF actors override `getHitInfoList()` to remove current Stay With Me bodies before collision damage, including incidental contacts. Only LF-owned hit lists change; native zombie navigation and other attackers are untouched. The filter returns excluded hit entries to CombatManager's pool and consults the current Lua adapter for unmarked mirrors, without retaining body identity across reuse.
