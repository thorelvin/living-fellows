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

For signatures and recovery, see the [reference](reference.md#lfplacesfind), the [guide example](../modding-guide/07-places.md) and [timing and recovery](timing.md#recover-after-a-missed-event-or-reload).
