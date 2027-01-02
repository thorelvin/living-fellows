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

A `walk_in` needs a hidden square with a way to the player. On blocked ground the search takes a few seconds, so the call returns a request number and the search goes on. If there is no way in, `spawn.finished` reports `failed` with `square_unsafe`. Ask again later, when the player may have moved.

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

## Dress someone in saved clothes

Clothes in `appearance.clothes` can carry a `tint`, `texture` and `baseTexture`. Each item supports only some of them, and the game returns a tint even for an item that can't be tinted. Before you save a style, ask the item what it supports:

```lua
local function styleOf(item)
    local entry, kind, look = { type = item:getFullType() }, item:getClothingItem(), item:getVisual()
    if not kind or not look then return entry end
    if kind:getTextureChoices():size() > 0 and look:getTextureChoice() >= 0 then entry.texture = look:getTextureChoice() end
    if kind:getBaseTextures():size() > 0 and look:getBaseTexture() >= 0 then entry.baseTexture = look:getBaseTexture() end
    if kind:getAllowRandomTint() then
        local color = look:getTint()
        if color then entry.tint = { color:getRedFloat(), color:getGreenFloat(), color:getBlueFloat() } end
    end
    return entry
end
```

A style the item doesn't support returns `nil, "spawn_invalid"` and the field, such as `appearance.clothes[3].tint`. In Living Fellows 0.27.523 and older, the spawn was accepted and then failed with `spawn_interrupted`.

## Draw something on the body

`appearance.bodyVisuals` draws items on the person without putting them on: a scar, body paint or a stump from another mod. The person doesn't own the item, and it can't be taken off or looted.

```lua
appearance = {
    clothes = { "Base.Tshirt_White", "Base.Trousers_Denim" },
    bodyVisuals = { "Base.Apron_Black", "Base.Apron_White" },
}
```

- **Several can share a place.** Both aprons above use the body location TorsoExtra, and both are drawn. `clothes` is different: two items there that use the same body location fail with `spawn_interrupted`.
- List up to eight different items, all in the same spawn.
- Living Fellows saves them with the person and draws them again after a load. If the mod they come from is gone, they are left out and the person still arrives.
- Each item needs its own `ClothingItem`. The game knows only one item for each, so two items that share one can't both be used.

An item that can't be drawn returns `nil, "spawn_invalid"` and its place in the list, such as `appearance.bodyVisuals[1]`. Lists count from 1, so that is the first item. The line in `console.txt` names the item and says what is wrong:

| The line says | What to do |
| --- | --- |
| `is not an item the game knows` | Write the module too, as in `MyMod.Stump_Left`, with the same capitals as in the item script. Check that the other mod is on. |
| `has no ClothingItem` | Add a `ClothingItem` to the item script, or choose another item. |
| `its clothing file didn't load` | Check the clothing XML and its entry in `fileGuidTable.xml`. |
| `shares the ClothingItem` | Give each item its own clothing XML and `ClothingItem`. |
| `is in the list twice` | Remove one of them. |

In Living Fellows 0.27.526 and older the line doesn't name the item, and the last three are accepted and then fail with `spawn_interrupted`.

## Keep a body as you made it

API 1.1 adds three optional fields to `lf.people.spawn`, for a stranger or a companion. Register with `api = "1.1"` to use them.

```lua
local request, why, where = lf.people.spawn {
    key = "nurse", how = "appear", recruited = true,
    at = { x = 10620, y = 9860, z = 0 },
    identity = { gender = "female", forename = "Nora", surname = "Pike" },
    modData = { ZD_LegL = true },
    legWound = { leg = "left", kind = "cut" },
    limp = "left",
}
```

- `modData` holds starting values for the person's mod data, where other mods can read them. Name every key you want to keep: a key you leave out is not saved. A later change to a named key is saved too, whoever makes it. Use text, numbers, true or false, or small tables of them.
- `legWound` is on the lower leg and heals by the game's own rules. You choose how bad it is:
  - `kind = "cut"` bleeds and needs a bandage. The person can walk.
  - `kind = "broken"` keeps the person on the ground until somebody splints the leg or carries them. It needs `recruited = true`, `how = "appear"` and a `key`. Read how the leg is doing with [`lf.people.get`](#read-a-starting-injury).
- `limp` has nothing to do with the wound. It stays when the wound has healed.

All three are on the person before `spawn.finished`. After a load they are on the person from the moment the person is back in the world. That is a little later than `game.ready`, or much later for someone far away. `lf.people.get(id)` has an `x` once they are there.

Change the limp later with the person's ID:

```lua
lf.people.setLimp(id, "right")
lf.people.setLimp(id, "none")
```

Someone with a limp walks slower and never runs, not even from danger. If the other leg has a worse wound, that one shows until it heals.

## Read a starting injury

If your story [starts with a broken leg](story-starts.md#start-with-a-broken-leg), use `local person = lf.people.get(id)` and then `local injury = person and person.injury`. Only the add-on that brought in this named companion can read the injury. The same reading can become available if the player accepts help for a named recruit who breaks a lower leg later. Each call gives a fresh copy.

| Field | What it tells you |
| --- | --- |
| `part` | `"LowerLeg_L"` for the left lower leg or `"LowerLeg_R"` for the right. |
| `fractureTime` | The game's current fracture value. A story's starting fracture begins at 30. Use it to track the injury without assuming a healing date. |
| `splinted` | `true` if there is a splint on this leg. |
| `splintFactor` | The support the splint provides. Zero means no effective support. |
| `mobility` | `"assisted"` if a splint is in place and its factor is positive. Otherwise `"down"`. |

Use `injury.mobility` to decide whether to suggest a splint or a walk with help. It describes what the leg can support. The companion may already be in the player's arms. Neither value permits independent travel. While the companion cannot walk alone, `lf.companions.sendAway` refuses a new departure with `companion_unavailable`.

Living Fellows omits `injury` once the fracture heals. It also omits it if the companion is unloaded, the leg cannot be checked or another add-on asks. A missing field alone cannot confirm recovery. Allow the story to continue without a reading.

## Check treatment and meals

Read `person.care` from `lf.people.get(id)` for your own named recruit. Living Fellows remembers the leg under care and checks it while the person is loaded. If a reading is missing, leave the outcome open. Each call returns a fresh copy.

Care records can survive healing. If the same leg breaks again, compare `worldAgeHours` with the start of the new injury before giving credit for a story task.

| Field | What you can learn |
| --- | --- |
| `part` | The lower leg under care, either `LowerLeg_L` or `LowerLeg_R`. |
| `fractured`, `bandaged`, `bleeding`, `splinted` | Current conditions. A bandage may stop the bleeding while the fracture remains. A confirmed `fractured == false` means this leg no longer has a fracture. Other wounds may remain. |
| `lastAttempt` | The last observed application of a bandage or splint that completed or was cancelled. |
| `lastBandage`, `lastSplint` | The latest completed application of each. A cancelled replacement preserves these records. Check the current conditions to see what is still in place. |
| `lastMeal` | The last verified bite while resting. Read `fullType`, `hungerRelief` (a positive change on the game's hunger scale), `interrupted` and `worldAgeHours`. |

Treatment records give `kind` (`"bandage"` or `"splint"`), `state` (`"completed"` or `"cancelled"`), `fullType` of the supply, and `worldAgeHours`. Check `by` for `"player"`, `"self"` or `"companion"`. Only another companion has a `helperId`. A completed application requires the action to use the actual supplies and change the correct leg. Opening a panel, lacking supplies or changing a body part directly gives no credit.

A hungry companion who cannot stand can eat safe, ready food they already carry. Give them time and space. First aid takes priority over eating. They stay seated and cannot go to a shelf. A handoff alone gives no meal record. An interrupted bite counts only when some food was consumed and hunger fell.

From 0.27.511, a recruited companion resting this way also uses a bandage they already carry when a wound is bleeding, and drinks safe water they already carry when thirsty. A bandage on the broken leg is recorded with `by = "self"`. A drink gives no record. They never fetch supplies, tear clothing or fit their own splint. Without supplies they wait for someone to help.

```lua
local person = lf.people.get(id)
local care = person and person.care
if care and care.splinted and care.lastSplint and care.lastSplint.by == "player" then
    -- The player fitted the last observed splint. Check mobility before offering a walk.
end
```

The optional records survive saves. An older world can have a real splint without a known helper. Check for each record before using it. Keep your own story progress in `lf.save.data` so the same meal or treatment can’t trigger a reward twice.

## Notice when somebody is hurt

`health.changed` comes when a companion, or a person an add-on brought in, gets worse or better. It needs API 1.2. The words are the same as in `lf.companions.get(id).health`: `fine`, `hurt`, `badly_hurt` and `critical`.

```lua
lf.events.on("health.changed", function(event)
    if event.health == "badly_hurt" and event.previous ~= "critical" then
        lf.player.think("That looks bad.")
    end
end)
```

It comes within a few seconds, and a point or two across the line doesn't count yet. The state somebody has after a load is not an event, so read it once in `game.ready`. A death has its own events, `companion.died` and `person.died`.

## Offer help to an injured companion

Let the player decide when to help. When the player asks about moving a companion, read `local status, reason = lf.people.rescueStatus(id)`. Use the stable companion ID from `lf.companions.list()` or `lf.people.find(key)`. Any active add-on can ask about assistance for a loaded recruit. The [injury reading](#read-a-starting-injury) stays private to the add-on that brought them in.

[A Steady Hand](../../addons/examples/steady-hand) shows how to put the choices in a companion’s menu and offer a destination from the ground menu.

Public requests require a recruit. They cannot target a member of another group or someone in a recruitment trial. In the built-in garage encounter, Eli can accept help before joining once he trusts the player and has received a splint and a bandage. Those offers belong to the encounter. Add-ons receive no `rescue.changed` reports for them.

| `status.state` | What it means |
| --- | --- |
| `available` | A recruit with one fractured lower leg can enter care. They are still on their ordinary order. |
| `down` | The companion needs help to move. A splint could let them walk with support. |
| `assisted` | The splint can support the leg. The player can offer a hand when both are ready. |
| `carry`, `help_walk` | The player is helping, possibly still lifting or setting the companion down. |

Check `status.canCarry`, `status.canAssist` and `status.canSetDown` before suggesting a choice. These are preliminary checks. They do not reserve room, guarantee a safe landing or tell you whether an offer is already open. A missing status may mean the person is away or a recruit cannot enter care right now.

Before the first lift, have the player stand beside the patient on a separate clear square on the same floor. Both people should be awake with empty hands and their current actions finished.

| Call | What the player can choose |
| --- | --- |
| `lf.people.carry(id)` | **Carry**. The player controls travel after the lift. A splint is optional. |
| `lf.people.assist(id)` | **Help walk**. The splint must provide support. Wait until the pair are ready before offering a destination. |
| `lf.people.walkWith(id, target)` | **Walk here together**. For a pair in `help_walk`, supply one [exact map point](reference.md#exactmappoint) with only whole `x`, `y` and `z`. Choose a loaded square with a clear straight path on the same level, 1 to 12 tiles between square centres. The pair turns on the spot first if needed. Leave space for both along the entire stretch. |
| `lf.people.setDown(id)` | **Set down** or **Stop helping**. Stop on a clear, level landing first. Even when `canSetDown` is true, the game checks for a safe resting place when the player accepts. |

Each call returns `true` when the card appears, or `false, reason` if Living Fellows cannot show it. A card names your add-on and the companion. A walk also shows its destination. Only one card can be open across all add-ons. Leave the choice to the player and allow another way through the story.

For an ordinary recruit, accepting **Carry** or **Help walk** first puts them on Stay to rest. The player needs to stay beside them while they settle. If the lift cannot start, the companion keeps resting and still needs help until the leg heals. Looking at a choice or declining it leaves the order alone.

### Follow a request

Register `lf.events.on("rescue.changed", listener)` before making an offer. Your listener receives `id`, `action` and `state` on a later update. The calls take no completion callback. The player can still decline after a successful return.

- Before movement, `declined` means **Not now**, `expired` means the 15 seconds ran out and `changed` means the request could no longer start. Living Fellows checks the situation again on acceptance, including the direction and space for an assisted walk.
- `started` means the action began. For `carry` and `assist`, wait for `ready` before suggesting the next step.
- `walkWith` reports `arrived` for one completed stretch. The player is still helping. Each new destination needs a fresh choice.
- `released` reports a completed set-down. An action that stops early can report `interrupted`. Check on the companion before suggesting anything else.

Only the add-on that asked receives updates for that action. If one add-on suggested `assist` and another suggested `setDown`, each hears `released` for its own action. There is no history or request handle. After a missed event or reload, read `rescueStatus(id)` again. A current position can help you decide whether the pair reached a destination. Never replay a choice automatically.

Line up with the stairs before starting down. A sharp turn at the edge can break contact. Stop on a clear landing to put the patient down.

A lift ends on reload. If the pair were on stairs or sharing a square, the patient can return to a recent safe spot they occupied on level ground. The player may need to go back a few steps. Plan a clear place to rest before asking the player to save.

If a hazard blocks that spot, Living Fellows can keep the patient's current treatment and belongings on file while waiting to restore them. Allow time for the area to load. Ask the player to clear the spot and step aside. A missing status during this wait does not mean the person died. Keep their original ID and check again when the player returns.

### If the card cannot open

| Reason | What to do |
| --- | --- |
| `rescue_busy` | Let an existing offer, action or transition finish. |
| `rescue_hands_full`, `rescue_too_far` | Free both people's hands and bring them side by side on clear ground. |
| `rescue_tired`, `rescue_overloaded` | Give the player a rest or lighten their load. |
| `rescue_target_invalid` | Check the target fields, distance and floor. Pick a clear straight path with room to turn. Doorways and stairs need a carry. |
| `rescue_landing_required` | Finish walking and stop on a clear landing before trying to set down. |
| `rescue_unavailable` | Check the ID, recruit, injury and current help. A missing square or lack of room for the card can also prevent an offer. |
| `api_unavailable` | Leave the offer out while the add-on or people API is inactive. |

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
