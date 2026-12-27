<!-- SPDX-License-Identifier: MIT -->

# Bringing people into Living Fellows

API 1.3 lets a story or NPC add-on bring people into a single-player save. Register with `api = "1.3"` and wait for `game.ready` before requesting an arrival. You can bring a person directly to a loaded, safe square or have them walk in from out of sight.

```lua
local request, reason, field = lf.people.spawn {
    how = "walk_in",
    recruited = true,
    at = { x = campX, y = campY, z = 0 },
    key = "relief_worker",
    identity = {
        gender = "female",
        background = "nurse",
        personality = "caring",
    },
}
```

A request handle confirms that Living Fellows accepted the arrival. Wait for `spawn.finished` or call `lf.people.spawnStatus(request)` to get the actual person ID. Record the handle and your own contract state in a save section for a reload while the arrival is pending. Resolve a returning named person with `lf.people.find("relief_worker")`. A key belongs to your add-on, and one living, neutral or pending person can hold it at a time.

You can supply an outfit, clothing, body visuals, carried items and a held weapon. The game validates the item scripts, outfit, background, personality and perk IDs when you request the person. A loaded gun uses its native magazine or tube. The `weapon.ammo` field sets the count of loose reserve rounds. Input health, needs and perks set starting condition.

Use `recruited = false` for a stranger. Give them a stay in game hours and optional greetings from voice topics your add-on owns. The player can approach and Talk through the ordinary interaction. A `canRecruit` callback receives `{ person = id }` and returns true when the player can recruit them. Add-on Folk recruitment also supplies the current story `stage`. A named stranger that needs a recruitment check keeps that requirement when the save reopens. Restore the callback with `lf.people.setCanRecruit(key, callback)` in your add-on. While a check is unavailable, Talk refuses recruitment.

`lf.people.get(id)` reads a companion, an add-on stranger or a member of add-on Folk. Find the exact contacting Folk member in `folk.met.person` when present. A neutral person has no companion order or camp role. Treat physical details that are absent while an actor is unloaded as unknown.

## Change condition and handle departures

Use `lf.companions.adjust(id, changes)` to apply health, need or perk deltas. Use the measured return values for follow-up decisions. A health adjustment leaves a companion with at least 25 health. Unloaded, stored or away companions can refuse a change. `lf.companions.sendAway` starts the ordinary departure. Wait for `companion.left` with `reason = "sent_away"` to observe completion. `lf.companions.zombify` uses native death and reanimation when the sandbox allows it. Deal with a refusal such as a companion being away as part of the story.

An add-on can add context-menu interactions through `lf.interactions.define`. The availability and click callbacks take the exact person ID. Check the ID again when committing a trade or another action whose requirements can change while the menu is open.

Removing an add-on keeps its recruited companions and their source IDs. Its unplaced pending requests fail and its unrecruited strangers depart when unseen. A save section preserves your add-on state while removed.

## Companion commands and interrupted actions

A command to a companion ends what they are doing. This includes changing a setting such as scavenging. Protected treatment, driving and survival actions can refuse an order or delay it. A timed action or behavior ended before it begins receives no `stop`, `complete` or `perform` callback. Offer it again if the work is still needed.

See [Timing and recovery](timing.md) for move completion, stop callbacks and session handles.

API 1.4 adds `moveTo`, `moveStatus`, `stopMove`, `order` and `emote`. An emote answers `companion_busy` while someone walks, loots, dresses or pauses between two actions. Try again a second later. A route may wait, play an emote or speak at each stop. Its handle lasts for the session. Downtime activities can set `priority` to `low`, `normal` or `high`. Omit it for `normal`.

## Influence which zombies companions engage

Define `lf.targets.define { name = "inside_pen", modDataKey = "yourmod_inside_pen", rule = "ignore" }` during registration. A match requires the exact mod-data key to be true. Use one add-on-owned key per rule. An ignore rule yields to close self-defence, and a priority rule yields to an active grab. The rules affect Living Fellows companions' choices. Let the game handle zombie targeting and navigation.

[Hired Hand](../../addons/examples/hired-hand) · [Zombie Pen](../../addons/examples/zombie-pen) · [Field Serum](../../addons/examples/field-serum) · [Complete API reference](reference.md)
