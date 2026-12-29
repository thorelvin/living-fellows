<!-- SPDX-License-Identifier: MIT -->

# Bringing people into Living Fellows

A story or NPC add-on can bring people into a single-player save. Wait for `game.ready` before requesting an arrival. You can bring a person directly to a loaded, safe square or have them walk in from out of sight.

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

A request number confirms that Living Fellows accepted the arrival. Wait for `spawn.finished` or call `lf.people.spawnStatus(request)` for the outcome and the actual person ID on success. Save the request number and your story stage to recover on reload. Resolve a returning named person with `lf.people.find("relief_worker")`. A key belongs to your add-on.

You can supply an outfit, clothing, body visuals, carried items and a held weapon. The game validates the item scripts, outfit, background, personality and perk IDs when you request the person. A loaded gun uses its native magazine or tube. The `weapon.ammo` field sets the count of loose reserve rounds. Input health, needs and perks set starting condition.

Use `recruited = false` for a stranger. Give them a stay in game hours and optional greetings from voice topics your add-on owns. The player can approach and Talk through the ordinary interaction. A `canRecruit` callback receives `{ person = id }` and returns true when the player can recruit them. Add-on Folk recruitment also supplies the current story `stage`. While a check is unavailable, Talk refuses recruitment.

A named stranger needs a saved flag and a check your add-on registers each time Lua loads. In this example `saved` is your story table. Call `spawnMabel(at)` after `game.ready` with a map point.

```lua
local function ready() return saved.stage == "found_the_letter" end

assert(lf.people.setCanRecruit("mabel", ready))

local function spawnMabel(at)
    return lf.people.spawn {
        how = "walk_in", at = at, key = "mabel",
        recruited = false, stayGameHours = 24, canRecruit = ready,
    }
end
```

The `canRecruit` field in `spawn` marks Mabel as needing a check. The function registered with `setCanRecruit` supplies that check again after reload. If the check is missing for a guarded stranger, recruitment is refused.

### Is she here yet?

Read the person first, then the request.

| You read | What it means |
| --- | --- |
| `people.find(key)` returns an ID and `people.get(id)` a person | She is here. |
| `people.find(key)` returns an ID, but `people.get(id)` returns nil | She is on her way, or the save is still loading her. Wait and read again. |
| `people.find(key)` returns nil and `"died"` or `"left"` | She is gone for good. Give the story an ending for it. |
| `people.find(key)` returns nil alone | She was never brought in, or the arrival failed. Read `people.spawnStatus(request)` for the reason, wait for a better moment and ask again. Give up after a few tries. |

`lf.people.get(id)` reads a companion, an add-on stranger or a member of add-on Folk. Find the exact contacting Folk member in `folk.met.person` when present. A neutral person has no companion order or camp role. Treat physical details that are absent while an actor is unloaded as unknown.

## Change condition and handle departures

Use `lf.companions.adjust(id, changes)` to apply health, need or perk deltas. Use the measured return values for follow-up decisions. A health adjustment leaves a companion with at least 25 health. Unloaded, stored or away companions can refuse a change. `lf.companions.sendAway` starts the ordinary departure. Wait for `companion.left` with `reason = "sent_away"` to observe completion. `lf.companions.zombify` uses native death and reanimation when the sandbox allows it. Deal with a refusal such as a companion being away as part of the story.

An add-on can add context-menu interactions through `lf.interactions.define`. The availability and click callbacks take the exact person ID. Check the ID again when committing a trade or another action whose requirements can change while the menu is open.

Removing an add-on keeps its recruited companions and their source IDs. Its unplaced pending requests fail and its unrecruited strangers depart when unseen. A save section preserves your add-on state while removed.

## Send a story character to a new spot

Use `lf.people.moveTo(id, target, onFinished)` for your own loaded, unrecruited
stranger or Strange Folk character. Give a square such as `{ x = 10620, y = 9800, z = 0 }`
or the same [route](reference.md#companionroute) you would give a companion.
Make sure the first square is loaded and clear. Someone in danger, on an escort,
in a scene or in the middle of a trade may have to finish first.

Read `lf.people.moveStatus(handle)` for progress, or use `lf.people.stopMove(handle)`
to interrupt the walk. Companion and story handles work only with the family of
calls that issued them. A conversation pauses the walk. The person can defend
themselves along the way. Listen for `move.reached` at a stop and `move.finished`
at the end. A loop has no final stop.

Only `arrived` replaces the saved destination. A stranger stays there past their
usual departure time. A Folk character keeps their home and its contents,
and starts their ordinary route from the new spot. To send them away permanently,
use `lf.people.leave(id)` for a stranger or `lf.folk.leave(name)` for Folk.
After loading, check your saved story stage before you restart any unfinished walk.

## Companion commands and interrupted actions

A command to a companion ends what they are doing. This includes changing a setting such as scavenging. Protected treatment, driving and survival actions can refuse an order or delay it. A timed action or behavior ended before it begins receives no `stop`, `complete` or `perform` callback. Offer it again if the work is still needed.

See [Timing and recovery](timing.md) for move completion, stop callbacks and session handles.

Start a route with `moveTo`, check it with `moveStatus` and stop it with `stopMove`. Use `order` for a built-in instruction or `emote` for a gesture. An emote answers `companion_busy` while someone walks, loots, dresses or pauses between two actions. Try again a second later. A route may wait, play an emote or speak at each stop. Its handle lasts for the session. Downtime activities can set `priority` to `low`, `normal` or `high`. Omit it for `normal`.

## Say one line

`lf.people.say(id, text)` makes one person say exactly that line.
It works in danger, so it suits a warning. It answers `speech_cooldown` while
that person's last line is still showing, and `person_busy` during a scene.

## Play a scene

`lf.people.playScene` plays lines, emotes, pauses and thoughts in
order. The people can be companions and your own strangers and Folk. A stranger you
escort is still yours alone. Name one to four people and write up to 32 beats:

- `who` with `say`, `emote` or both. The others turn towards the speaker.
- `think` shows a thought above the player. The player never speaks.
- `wait` adds seconds after the beat, or is a pause by itself.

Everyone in the scene stops what they are doing and stays until it ends. Then
they carry on with the same order. The first beat plays once they have stopped,
after four seconds at most. Someone in a chair stays seated, and someone in the
way may still step aside to let another person past. A scene walks nobody
together, so bring companions close with `moveTo` first. If the speaker is still
showing another line, the beat waits until it is gone. Living Fellows starts no
small talk while a scene runs. Waits don't run while the game is paused.

Someone on the way somewhere is left alone, and the scene is refused with
`person_busy`. That holds for a `moveTo` route, also at its stops, and for the
player's Move here. Wait for `move.finished`, or stop your own walk, and ask again.
The other way round, `moveTo`, `order` and `emote` answer `companion_busy` for someone
in a scene, and `escort`, `standoff` and `leave` answer `person_busy`. Only the
player's own orders end it. You can play a scene with a stranger you escort: they
stand still for it and follow again afterwards. The escort's `hours` run on, and an
arrival waits until the scene is over.

The scene can end when someone becomes unavailable, sees danger or answers
an alarm, when the player starts a conversation with one of them or gives one of them or
their group an order, or when people move apart. While it runs, everyone must stay within 16 metres of the first person
in alphabetical order, and the player within 30 metres of someone on the same
floor. `lf.people.stopScene` also ends it.

Every result's `beat` is the number of the last beat played. To carry on after an
interruption, save the next one and pass it as `from` when the conditions allow a
new scene. One past the last beat is fine: that scene finishes without a line.
Scenes and their recent endings disappear on reload.

```lua
local gateBeats = {
    { who = "jack", say = "You left the gate open." },
    { who = "maria", say = "Then we'd better close it." },
}

local function playGateScene(lf, jack, maria, from, report)
    return lf.people.playScene({ people = { jack = jack, maria = maria }, beats = gateBeats, from = from },
        function(result)
            report(result.outcome, result.beat + 1, result.reason)
        end)
end
```

## Give a companion a memory

`lf.companions.remember(id, text)` keeps a line for a recruited
companion. Write it in their own words: "You came back for me at the bridge."
The journal shows it, and they tell it the next time the player asks what they
remember. It changes no trust, bond or mood. Use `lf.companions.adjust` for that.

The text is saved in the language it was written in and stays if your add-on is
removed. Each add-on can give one companion eight memories. A ninth replaces your
oldest, and the same text again counts as your newest.

## Influence which zombies companions engage

Define `lf.targets.define { name = "inside_pen", modDataKey = "yourmod_inside_pen", rule = "ignore" }` during registration. A match requires the exact mod-data key to be true. Use one add-on-owned key per rule. An ignore rule yields to close self-defence, and a priority rule yields to an active grab. The rules affect Living Fellows companions' choices. Let the game handle zombie targeting and navigation.

[Hired Hand](../../addons/examples/hired-hand) · [Zombie Pen](../../addons/examples/zombie-pen) · [Field Serum](../../addons/examples/field-serum) · [Complete API reference](reference.md)
