<!-- SPDX-License-Identifier: MIT -->

# Households and bandit camps

Define a group while Lua loads with `kind = "household"` or `kind = "bandits"`. This household can enter the ordinary random pool between world days 2 and 12, inclusive. A group appears at most once per world.

```lua
local API = require "LivingFellowsAPI"
local lf = assert(API.addon {
    id = "example.groups", name = "Roadside Household", version = "1.0", api = "1.0",
})

assert(lf.groups.define {
    name = "roadside_household",
    kind = "household",
    label = "Roadside household",
    members = {
        {
            identity = { gender = "female" },
            appearance = { outfit = "Farmer" },
            skills = { Woodwork = 3 },
            kit = { "Base.Hammer", "Base.Plank", "Base.Nails" },
        },
    },
    firstDay = 2,
    lastDay = 12,
})
```

Supply `where = { at = { x, y, z }, radius = number }` to place a group at a loaded building. Placed groups use that home and its chase radius. The defaults are 20 metres for a household and 24 for bandits. A placed camp takes no random camp slot.

Use `spawn = "manual"` to choose a home at runtime with `lf.groups.place(name, id)`. The assignment is saved. Before the group is created, the add-on can use the same group name to replace a home that becomes blocked for it or whose building ID no longer resolves.

Each definition has one to four members. Each member can bring skills by their exact game ID (carpentry is `Woodwork`), starting trust and bond, clothes, up to 20 items and a weapon. A supplied kit or weapon replaces the default gear for that member. A camp's arms affect how its members confront the player. Add up to four groups per add-on and sixteen overall.

`firstDay` and `lastDay` control when a group may first appear. Living Fellows still checks the sandbox and the site. `lf.groups.get(name)` reads the saved group and member states. Permanent recruits stay if the add-on is removed. See [Compatibility and saves](compatibility.md).

## Choose how a household treats visitors

Set `visitors` on a household to decide what happens when the player comes near. Leave it out for `"warn"`.

| `visitors` | What the player meets |
| --- | --- |
| `"warn"` | The ordinary household. They call out, warn an uninvited visitor indoors and then turn hostile. |
| `"welcome"` | Someone greets the player and invites them in. Walking in is fine. |
| `"ignore"` | Nobody comes to the door or minds a visitor. The player can still talk to them. |
| `"attack"` | They are hostile from the start. |

Aiming a weapon at the residents, stealing and violence still count against the player, also in an open house. Empty hands never count. A raised weapon counts once, and again if the player keeps it raised for another five seconds. Once a household turns hostile, the ordinary rules apply. An open house does not make the player a guest: only an agreement grants safe rest. The setting is read from the definition each time, so a later version of the add-on can change `warn`, `welcome` and `ignore` in an existing save. `attack` sets how the household feels when it is created. Bandit camps refuse the field.

## Give the house a burglar alarm

Set `alarm = true` on a household or a bandit camp, and its alarm goes off when the player comes inside without being invited. It needs API 1.2. The noise draws zombies, as any house alarm does.

It rings once in a world, and only while the house has power. The people who live there never set it off, and neither does a guest, a household with `visitors = "welcome"` or `"ignore"`, or one that is `tolerated` or `trusted`. It is part of the definition, so a later version of your add-on can change it in an existing save.

Set `alarm = false` for a house that is always quiet. Leave it out and a household is quiet too, while a camp keeps whatever alarm the game gave the building.

## Invite a visitor

Once your household has formed, a story event, a letter or a conversation can grant the player a visit. The residents can be off screen. Check the result before telling the player they are welcome.

```lua
local invited, reason = lf.groups.invite("roadside_household", 2)
```

The duration is in game hours. Use at least `1 / 60` for one game minute and at most the household's normal visit length, which defaults to 12 hours. A repeat invitation can extend the visit. A shorter one keeps the later deadline. Guest access is saved with the household. Only an ordinary agreement can grant safe rest. Extending a visit leaves that separate deadline unchanged.

| Refusal | What the author can do |
| --- | --- |
| `group_not_found` | Use your own registered local name. |
| `invite_hours_invalid` | Check the duration. Try one game minute for a short visit. |
| `household_invite_unavailable` | Check `lf.groups.get(name)` for a formed, non-hostile household with someone still at home. Resolve any objection or lower a raised weapon. Bandit camps cannot invite guests. |
| `api_unavailable` | Check that the add-on is active and wait for the world to be ready. |

Leave the call out for ordinary household rules. Trading gives no automatic invitation. An uninvited visitor can still be warned, and the household can turn hostile. Loading a save resumes the trespass countdown with its previous warnings. Theft and threats can end an invitation.

## Follow what happens to them

API 1.2 tells your add-on about its own households and camps. Register with `api = "1.2"` to use it.

```lua
lf.events.on("group.changed", function(event)
    if event.name ~= "roadside_household" then return end
    if event.standing == "hostile" and event.cause == "theft" then
        -- They caught the player stealing. Move your story on from here.
    end
end)
```

| Event | When it comes |
| --- | --- |
| `group.appeared` | The people are in the world. The player may not have seen them yet. |
| `group.met` | The player has come close enough for the household to notice, or the camp has seen the player. |
| `group.changed` | Their standing is different. `previous` holds the old one. |
| `group.gone` | Nobody is left. `outcome` is `destroyed` when everyone died, otherwise `dispersed`. |

Each comes once for each change, a moment after it happens, and a load repeats nothing. Several quick changes can arrive as one. If the player removes your add-on and brings it back, it hears how things stand then. A group from an older save starts in silence: read it with `lf.groups.get`.

When something turned them hostile, the event has a `cause`. `lf.groups.get(name).hostileCause` has the same word for as long as they stay hostile.

| Cause | What the player did |
| --- | --- |
| `weapon` | Aimed at them. |
| `trespass` | Stayed in the house after the last warning. |
| `theft` | Took their things. |
| `violence` | Hurt someone, or broke their barricades. |
| `murder` | Killed one of them. This word replaces any earlier cause. |
| `story` | Nothing. Your add-on turned them with `setStanding`. |
| `other` | Something else. Later versions can add words, so treat one you don't know as `other`. |

Bandits, and a household with `visitors = "attack"`, are hostile from the start and have no cause until the player gives them one.

## Let them forgive, trust or turn on the player

`lf.groups.setStanding(name, standing)` changes how your own household feels. The residents can be off screen. It needs API 1.2.

```lua
-- The player brought the stolen medicine back.
local ok, why = lf.groups.setStanding("roadside_household", "wary")
```

| `standing` | What the player meets |
| --- | --- |
| `"trusted"` | They talk and trade on their best terms. |
| `"tolerated"` | The player has done them some good. |
| `"wary"` | Where an ordinary household starts. They warn strangers who come inside. |
| `"hostile"` | They fight. `cause` reads `story`. |

Any standing but `"hostile"` also forgives everything the player has done and ends a fight that is going on. Nothing they do is locked: a new theft or shot counts again. Trust is no invitation to come in and rest. For that, call [`lf.groups.invite`](#invite-a-visitor) as well.

Ordinary households never forgive a murder, and yours won't by accident. If that is the story you want to tell, say so:

```lua
lf.groups.setStanding("roadside_household", "wary", { forgiveMurder = true })
```

| Refusal | What the author can do |
| --- | --- |
| `murder_not_forgiven` | The player has killed one of them. Write the story around it, or add `forgiveMurder = true`. |
| `household_standing_unavailable` | Check `lf.groups.get(name)`. The household must be `active`. Bandit camps are refused. |
| `standing_invalid` | Use one of the four words above, and only `forgiveMurder = true` in the options. |
| `group_not_found` | Use your own registered local name. |

## Why is the group still waiting?

Read `lf.groups.get(name)` on the handle that registered the group. A waiting group may have no current explanation. Show the author a next step when `waitingReason` is known. Omit missing numbers, even when an earlier check returned them. Zero is a real count.

| Reason | What to try |
| --- | --- |
| `first_day_not_reached` | Check `firstDay`. For a random encounter, the first eligible day also depends on the first daily roll for that kind. The group can appear later. |
| `households_disabled`, `bandits_disabled` | Check the corresponding world setting. |
| `home_unloaded` | Approach the building and check it once the area has loaded. |
| `home_waiting_unseen` | There are enough clear positions but too few are hidden. Step out of sight, look away and check again. |
| `home_searching` | Allow the placement search to continue. A one-off preview can run out of time before reaching a decision. |
| `home_no_clear_square` | Check furniture and occupancy. When available, compare `availableSquares` with `requiredSquares`. For a manual home, check room exits too. |
| `home_not_a_house`, `home_has_no_ground_floor` | Pick a point inside a building with usable ground-floor space. |
| `home_burned`, `home_in_camp`, `home_safehouse`, `home_claimed`, `home_protected` | Select another eligible building. Leave the existing contents, reservations and protections in place. |
| `clearing` | Let the requested clearing finish. |
| `actor_provider_unavailable` | Check that ZombieBuddy loaded the Living Fellows bridge. |
| `native_actor_capacity_reached` | Wait until there is room for the whole group. Characters stored in vehicles count too. |
| `faction_save_limit_reached` | Check the world's saved group limit before planning another household. |

Reading status uses the latest placement observation. It does not survey the house. A new attempt can change the answer. A search spread over several updates omits the total because people can move between checks. Reloading discards the observation. Once the group appears or retires the waiting fields disappear.

[Complete kit fixture](../../tests/api/fixtures/guide/groups/42/media/lua/shared/LFGuideGroups.lua) · [API reference](reference.md)
