# People in a story

A **companion** has joined the player's party. Read their current state with `lf.companions.get(id)`. The result is a snapshot, a copy of what Living Fellows knew at that moment. Read it again when the story needs a current answer.

If your story gives a companion [a broken leg](11-stories.md#help-a-companion-with-a-broken-leg), call `lf.people.get(id)`. Look for `injury` on that snapshot when the companion is present. Only the add-on that brought them in can read it.

To offer help to a recruit, use `lf.people.rescueStatus(id)`. Look for `canCarry`, `canAssist` and `canSetDown` when deciding which choices to show. [A Steady Hand](../../addons/examples/steady-hand) adds these choices without needing the companion’s private injury details.

## A visitor or a resident

Use `lf.people.spawn` for a stranger your add-on requests while the game is running. Give the person a stable key such as `courier`. The call returns a request number when it accepts the arrival. Pass that number to `lf.people.spawnStatus` for the outcome. `lf.people.find(key)` can return the person's ID while the request is pending. Check `lf.people.get(id)` for a current person, and plan for the saved fates `died` and `left`.

**Strange Folk** are encounters defined before the save loads. Living Fellows handles when they appear, how their menu choices work and whether they can join. Use a placed Folk definition if the person belongs at a particular home. Check `lf.folk.get(name)` to tell a waiting encounter from one that already ended. You can [change their stage or arrange their departure](../api/strange-folk.md#change-the-stage-or-end-a-visit) from a distance.

Start with one person and decide how the player can leave the meeting. Then decide whether the person can join. Use [Bringing people into Living Fellows](../api/people.md), [Strange Folk](../api/strange-folk.md) and [Placed Folk](../api/placed-people.md) for the three sets of options.

## What to expect from a stranger

- **Arriving.** With `walk_in`, `spawned` means the person is in the world but out of sight. They still have to walk to you. With `appear`, they are at the spot you chose.
- **Joining.** The player right-clicks them, chooses **Talk to** and their name, then **Ask about joining**. Your `canRecruit` check decides if they accept.
- **Leaving.** After `lf.people.leave`, they walk away from the player. They are gone once nobody has seen them for a moment, and then `lf.people.find` returns `"left"`. In open ground they can stop at a distance and stay in view. They are gone as soon as the player looks away or walks off.
- **Staying too long.** When `stayGameHours` runs out they leave the same way, even if they could have joined. An escort or a walk you started finishes first.

## Draw a scar or a stump on someone

`appearance.bodyVisuals` in `lf.people.spawn` draws items on the body without putting them on. Use it for body paint, scars or another mod's stumps. Write the exact item types, with the module, as in `appearance = { bodyVisuals = { "Base.Apron_Black", "Base.Apron_White" } }`.

List up to eight different items. Several can share a body location: both aprons use TorsoExtra, and both are drawn and come back after a load. In `clothes`, two items with the same body location make the arrival fail.

Each item needs its own `ClothingItem` in its script. If one can't be drawn, the spawn returns `spawn_invalid` and its place in the list, such as `appearance.bodyVisuals[1]` for the first. The line in `console.txt` names the item and the cause. [What each line means](../api/people.md#draw-something-on-the-body).

## Bring in a visitor

Write the person's name and any lines they say using the [writing rules](../api/style.md).

```lua
local API = require "LivingFellowsAPI"
if not API then return end
local lf, reason = API.addon {
    id = "yourname.wade", name = "A Roadside Visitor", version = "1.0", api = "1.0",
}
if not lf then return print("[Visitor] " .. tostring(reason)) end

local saved = assert(lf.save.data({}))
assert(lf.events.on("game.ready", function()
    -- fate says how it ended if he is gone for good. Don't ask for a second Wade.
    local id, fate = lf.people.find("wade")
    if fate or (id and lf.people.get(id)) then
        print("[Visitor] " .. (fate or id))
        return
    end
    -- Already asked for. Look how it went instead of asking again.
    if saved.request then
        local status, detail = lf.people.spawnStatus(saved.request)
        print("[Visitor] " .. status .. (detail and " " .. detail or ""))
        return
    end
    local player = getSpecificPlayer(0)
    if not player then return end

    -- "wade" is your own name for him. recruited = false makes him a visitor.
    local request, why = lf.people.spawn {
        key = "wade", how = "walk_in", recruited = false, stayGameHours = 48,
        at = { x = math.floor(player:getX()), y = math.floor(player:getY()), z = player:getZ() },
        identity = { gender = "male", forename = "Wade", surname = "Ellis" },
    }
    if not request then return print("[Visitor] " .. why) end
    -- Without this, a load at the wrong moment brings two of him.
    saved.request = request
end))
assert(lf.events.on("spawn.finished", function(event)
    if event.key == "wade" then print("[Visitor] " .. tostring(event.id or event.reason)) end
end))
```

Change Wade's name and how long he stays first. In a safe area he can walk in near you. The console shows his person ID on arrival or the reason an accepted request failed. On reload the example reads the named record or request status. It makes one accepted request per world, even if that arrival fails. To try again after a failure, use the pattern in [A whole small story](11-stories.md#a-whole-small-story).
