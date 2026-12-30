# Building searches and prepared places

From `game.ready` onward, use `lf.places.inspect({ x = 10620, y = 9800, z = 0 })` to read one square. All three coordinates must be whole numbers. Supply the selected floor, including a negative level for a basement. A missing square returns `loaded = false`. Wait until the area is loaded before judging a house.

Only use facts the snapshot contains. `walkable` describes the floor and local clearance, while `occupied` reports moving objects. A walkable tile can still be in a sealed room. Use [the group site check](../modding-guide/10-groups.md#check-a-house-before-assigning-it) for actual placement. Use `lf.places.describe` for words to display.

Use `lf.places.find` after `game.ready`. It uses map data, so the building can be outside the loaded area. Filter by `kind`, by a list of required `rooms`, or by `minDistance` and `maxDistance` from the nearest wall. The origin is the player unless you give `near = { x, y }`. Room names come from the map and are compared without case. A search skips houses the player has visited unless `allowVisited` is true. It also skips camp and safehouse footprints, occupied or reserved buildings, stash houses and buildings too large for Living Fellows. If it finds a match, it returns the building ID, kind, room names, coordinates and a description.

Pass the ID as `place` in `lf.places.prepare` when any thing uses `room`. Each entry sets out one defined note, item, body or blood splat count. `inside = true` tries a container with room for the item or note and otherwise leaves it in the open. The game chooses which way a body lies. A world without zombies can skip the body and still set out the other things.

Room placements can use a large connected area even when its exit is far away, and a small sealed space can fall back to another suitable spot.

Choose a local `name` for the order. Calling again with the same name and content is safe. A different order under a used name returns `place_taken` unless the previous order failed. Up to 32 names can be kept per add-on and 128 in a world, and found places count. The next new name returns `prepare_limit_reached`. The order stays `pending` while the site is unloaded, the add-on is away, or the player can see the placement squares. When visibility is the only issue, retries check the chosen squares and search again if a square becomes unusable. The saved receipts keep an interrupted order from setting out the same thing twice.

The first `prepare` or `groups.place` holds the building for its add-on. An order releases its reservation when it is found or fails. The same add-on can use the building for prepared things and its own people. Another add-on gets `place_taken`.

`lf.places.prepareStatus(name)` returns `pending`, `placed`, `found` or `failed`. If it fails, it also returns the reason. The add-on can reuse a failed name and choose a new site. The first time the player has a clear line to a prepared body, note or item square within six metres, its owner receives `place.found`. The original square counts if the thing has been carried away or the game skipped a body. When there are no body, note or item squares to find, blood squares count. Status stays `found` after a reload or a change of character. Companions leave the things alone until that sighting. Authored notes still follow the [note custody rules](notes.md).

For a person, `lf.people.spawn` accepts `at = { place = id, room = "bedroom" }` with `how = "appear"`. Omit `room` to use any room. The building must be loaded and have a clear, reachable square the player cannot see within 30 metres horizontally. If the search finds no such square, the arrival returns `square_unsafe`. A group declared with `spawn = "manual"` waits for `lf.groups.place(name, id)` before it can appear. Its members also need clear, reachable squares out of sight. Before the group is created, the add-on can replace a home that has become blocked for it or whose building ID no longer resolves. A successful replacement moves the group's reservation to the new home.

## Check the kitchen or a door

From `game.ready` onward, pass the exact square, including `z`. Use these
readings when something changes or when the player returns. Each call gives
you a copy. Reading it leaves the house and its contents alone.

This example follows one pot. Remember its game item ID when the player puts
it in the oven. A replacement pot of the same type must earn its own result.

```lua
local function checkPot(point, itemId)
    local stove, reason = lf.places.stove(point)
    if not stove then return nil, reason end
    if not stove.loaded then return "Wait for the kitchen to load." end
    if stove.present == false then return "The stove is gone." end
    if not stove.foods then return "Check the stove again." end
    for _, food in ipairs(stove.foods) do
        if food.itemId == itemId then
            if food.burnt or food.rotten then return "Discard this batch." end
            if food.cooked and food.burnt == false and food.rotten == false then
                return "The pot is cooked."
            end
            if stove.powered == false then return "The power is out." end
            if stove.active == false then return "The stove is off." end
            return "Check the pot again."
        end
    end
    return "Find the original pot."
end
```

A stove or microwave can be switched on without power. Food can keep cooking
briefly after shutoff. Check the actual food each time. The list covers food
directly in the appliance. Living Fellows omits the list if more than 16 items
are present or identity is uncertain. An empty list means no food was found
directly inside. Use `lf.places.inspect(point)` for `onFire` and `burntOut`.
A hot oven alone tells you neither.

For the edge between two tiles, call `lf.places.door(point, "south")`. The
same doorway is on the `"north"` side of the next square south. You can also
use `"east"` and `"west"`. Both squares must be loaded. A closed glass door
can block movement while allowing sight. `passageBlocked` describes the step
from your chosen side. `doorBlocksSight` describes the door alone. Check
`barricaded` and the combined `planks` on both sides after work finishes.

If a reading is absent, wait or offer a way to check again. `loaded = false`
means the area is unavailable. Only `present = false` confirms a missing
fixture. A garage door or player-built gate that the game reports only
through a secondary lookup leaves `present` unknown. A door check also stops
if it needs to examine more than 32 special objects. If two stoves share a
tile or the tile has more than 32 objects, the result leaves `present` out. Compare `instance` only within one session. A new value
can mean a replacement or an expired observation. Recheck after a change and
after every load. Keep story progress in the add-on's own save data.

## Watch an entrance or exit

Pass a circle or box to `lf.places.watch(area, onEnter, onLeave)`. Both callbacks
are optional. The default watches the player. Set `who = "companions"` on the
area to watch recruited companions or `who = "people"` for your own strangers
and Strange Folk. An escorted stranger stays in the latter group.

The events `place.entered` and `place.left` and their callbacks give the watch
handle, observed square and `who`. Read `"player"`, `"companion"` or `"person"`.
The last two also give the person's stable `id`. Use that ID to distinguish two
people passing through the same doorway.

The first observation is silent, even for someone already inside. A crossing
requires observations on opposite sides of the boundary. A quick visit between
samples can go unnoticed. Loading, death or losing the actor does not report an
exit. Recreate watches after loading and cancel finished ones with `lf.places.unwatch(handle)`.

## Time away from home

A player leaves for 12 game minutes, comes home, then leaves for 18 more.
The second trip lasts 18 minutes. The total time away is 30 minutes. On
return, the current trip is zero and the last completed trip is 18 minutes.

Give a zone a local [name](reference.md#name) and the same circle or box
you would pass to `watch`. Timed zones follow the player. Omit `who` or set
it to `"player"`. Include `z` for one floor or omit it to count a trip upstairs
as time at home. A box includes both end squares. A circle starts at the
centre of the named square. Check the actual building separately.

In this example, `lf` is your add-on handle. Set the bounds to the house
you have checked. Start tracking on every `game.ready` in a story that is
already running. If the player chooses the story later, start when the
house is accepted.

```lua
local home = { x1 = 10744, y1 = 9407, x2 = 10753, y2 = 9416 }

local function startHome()
    local ok, reason = lf.places.trackZone("home", home)
    if not ok then print("[Home] " .. tostring(reason)) end
end

local function checkHome()
    local zone, reason = lf.places.zoneStatus("home")
    if not zone then return nil, reason end
    if not zone.known then return nil end
    return {
        awayNow = not zone.inside and zone.outsideHours >= 0.5,
        awayInTotal = zone.totalOutsideHours >= 0.5,
        lastTrip = zone.lastOutsideHours,
    }
end

assert(lf.events.on("game.ready", startHome))
```

Call `checkHome()` from a slow task or a story decision. Defer the decision
if the first result is `nil`. A return on the same check as a deadline makes
`awayNow` false. Read `lastTrip` on a confirmed return. It stays available
until another trip finishes. For time at home, use `insideHours`,
`totalInsideHours` and `lastInsideHours`. All durations are in game hours.

Use a [watch](#watch-an-entrance-or-exit) for crossings. A zone sends no
events. Recheck the player, anyone travelling with them and any rescue in
progress before acting. The player can cross a doorway a moment before the
person they are carrying. Store a one-time outcome separately with
`lf.save.data` so a satisfied condition cannot issue it twice.

### What a zone remembers

- [Track](reference.md#lfplacestrackzone) the same name and bounds again
  to keep the clocks. Each add-on can save 16 zones, including inactive ones.
  A changed boundary returns `zone_name_taken`. A seventeenth name returns
  `zone_limit_reached`. [Stop](reference.md#lfplacesstopzone) a name to
  forget its hours and free its slot, even before tracking it again.
- [Read](reference.md#lfplaceszonestatus) after tracking in this session.
  An inactive or unknown name returns `zone_not_found`. A [snapshot](reference.md#zonesnapshot)
  is a copy. If `known` is false, wait for a fresh reading.
- Living Fellows checks about once a second, when you read and when the
  game saves. It counts time on the previous side until it observes the
  crossing. A quick trip between observations can go unnoticed.
- Loading on the same side with the same character resumes the confirmed
  interval. Time with the world closed never counts. Loading on a different
  side starts a fresh interval without inventing a crossing. A lost player
  reading, a clock that moves backwards or a save with tracking off also
  breaks the interval. Confirmed totals and completed trips remain.
  A new character starts at zero.

For signatures and recovery, see the [reference](reference.md#lfplacesfind), the [guide example](../modding-guide/07-places.md) and [timing and recovery](timing.md#recover-after-a-missed-event-or-reload).
