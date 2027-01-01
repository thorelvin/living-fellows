# Living Fellows Modding Guide

[Play Example 1, Til Death Us Do Part](01-introduction.md#play-example-1). You play Bob Smith. Your wife Kate has broken her leg. Before you go out for supplies, agree on how she'll know it's you at the door.

New to Lua? [Write Companion Log](02-first-addon.md). Then build [a whole small story](11-stories.md#a-whole-small-story): someone arrives, the player chooses and the ending lasts. For a bigger one, [follow Example 1 through its code](02-first-addon.md#inside-til-death-us-do-part). Ready to share it? See [which IDs you need and where to find them](16-publishing.md#three-ids-three-jobs). For help playing Living Fellows, see the [Field Guide](https://thorelvin.github.io/living-fellows/). For modding Project Zomboid itself, see [Read more](21-read-more.md).

## How do I...

### People

| I want to | API call | Chapter |
| --- | --- | --- |
| see when someone joins | [`lf.events.on`](../api/reference.md#lfeventson) | [First add-on](02-first-addon.md) |
| bring in a stranger | [`lf.people.spawn`](../api/reference.md#lfpeoplespawn) | [People](04-people.md) |
| find my stranger after a reload | [`lf.people.find`](../api/reference.md#lfpeoplefind) | [People](04-people.md) |
| see who is in the party | [`lf.companions.list`](../api/reference.md#lfcompanionslist) | [First add-on](02-first-addon.md) |
| read a companion's current state | [`lf.companions.get`](../api/reference.md#lfcompanionsget) | [People](04-people.md) |

### Talk

| I want to | API call | Chapter |
| --- | --- | --- |
| give a person one line to say | [`lf.people.say`](../api/reference.md#lfpeoplesay) | [Talking](05-talking.md) |
| give the player a choice | [`lf.dialogue.define`](../api/reference.md#lfdialoguedefine) | [Talking](05-talking.md) |
| add an action to a person's menu | [`lf.interactions.define`](../api/reference.md#lfinteractionsdefine) | [Talking](05-talking.md) |
| start a conversation from my own menu | [`lf.dialogue.open`](../api/reference.md#lfdialogueopen) | [Talking](05-talking.md) |
| make two people talk | [`lf.people.playScene`](../api/reference.md#lfpeopleplayscene) | [Talking](05-talking.md) |
| see where a scene stopped | [`lf.people.sceneStatus`](../api/reference.md#lfpeoplescenestatus) | [Recovery](14-recovery.md) |
| let a companion remember something | [`lf.companions.remember`](../api/reference.md#lfcompanionsremember) | [Talking](05-talking.md) |

### Moving

| I want to | API call | Chapter |
| --- | --- | --- |
| send a companion somewhere | [`lf.companions.moveTo`](../api/reference.md#lfcompanionsmoveto) | [Walking](06-moving.md) |
| help an injured companion move | [`lf.people.rescueStatus`](../api/reference.md#lfpeoplerescuestatus) | [Offer help](11-stories.md#offer-help-from-your-add-on) |
| give a stranger an escort | [`lf.people.escort`](../api/reference.md#lfpeopleescort) | [Walking](06-moving.md) |
| see how an escort ended | [`lf.people.escortStatus`](../api/reference.md#lfpeopleescortstatus) | [Walking](06-moving.md) |

### Places

| I want to | API call | Chapter |
| --- | --- | --- |
| give a spot a name in a line | [`lf.places.describe`](../api/reference.md#lfplacesdescribe) | [Places](07-places.md) |
| find a house | [`lf.places.find`](../api/reference.md#lfplacesfind) | [Places](07-places.md) |
| set out a place | [`lf.places.prepare`](../api/reference.md#lfplacesprepare) | [Places](07-places.md) |
| notice when the player enters a place | [`lf.places.watch`](../api/reference.md#lfplaceswatch) | [Places](07-places.md) |
| start counting time at home and away | [`lf.places.trackZone`](../api/reference.md#lfplacestrackzone) | [Places](07-places.md#how-long-has-the-player-been-away) |
| compare this trip with all trips | [`lf.places.zoneStatus`](../api/reference.md#lfplaceszonestatus) | [Example 1](02-first-addon.md#two-clocks-for-home) |
| forget a zone and its hours | [`lf.places.stopZone`](../api/reference.md#lfplacesstopzone) | [Places](07-places.md#how-long-has-the-player-been-away) |
| clear a small arrival area | [`lf.places.clear`](../api/reference.md#lfplacesclear) | [Places](07-places.md) |
| hold a house until someone gets there | [`lf.places.protect`](../api/reference.md#lfplacesprotect) | [Places](07-places.md) |

### Items

| I want to | API call | Chapter |
| --- | --- | --- |
| see what a companion can trade | [`lf.inventory.list`](../api/reference.md#lfinventorylist) | [Trades](08-items.md) |
| swap items with a companion | [`lf.inventory.exchange`](../api/reference.md#lfinventoryexchange) | [Trades](08-items.md) |
| check if an old trade went through | [`lf.inventory.status`](../api/reference.md#lfinventorystatus) | [Trades](08-items.md) |
| write a letter the player can pick up | [`lf.notes.define`](../api/reference.md#lfnotesdefine) | [Leave a note](08-items.md#leave-a-note) |

### Camp work

| I want to | API call | Chapter |
| --- | --- | --- |
| give a camp a new job | [`lf.jobs.define`](../api/reference.md#lfjobsdefine) | [Camp work](09-camp-work.md) |
| give companions something to do in a quiet moment | [`lf.downtime.define`](../api/reference.md#lfdowntimedefine) | [Camp work](09-camp-work.md) |
| add an order to the menu | [`lf.orders.define`](../api/reference.md#lfordersdefine) | [Camp work](09-camp-work.md) |

### Stories

| I want to | API call | Chapter |
| --- | --- | --- |
| put two people in a home | [`lf.groups.define`](../api/reference.md#lfgroupsdefine) | [Households](10-groups.md) |
| put a family in a house | [`lf.groups.place`](../api/reference.md#lfgroupsplace) | [Households](10-groups.md) |
| let a stranger make a demand | [`lf.people.standoff`](../api/reference.md#lfpeoplestandoff) | [Households](10-groups.md#give-a-warning-and-a-way-out) |
| give a player a job to follow in the Notebook | [`lf.quests.set`](../api/reference.md#lfquestsset) | [Notebook and stories](11-stories.md) |
| set a deadline in game hours | [`lf.timers.start`](../api/reference.md#lftimersstart) | [Story timers](11-stories.md#give-the-player-time) |
| offer a story in a new Solo game or require a particular house | [`lf.scenarios.define`](../api/reference.md#lfscenariosdefine) | [Notebook and stories](11-stories.md#offer-a-choice-at-the-start) |

### Zombies

| I want to | API call | Chapter |
| --- | --- | --- |
| have companions skip a marked zombie | [`lf.targets.define`](../api/reference.md#lftargetsdefine) | [Zombies](12-zombies.md) |
| recognize people from another mod | [`lf.npcs.define`](../api/reference.md#lfnpcsdefine) | [Zombies](12-zombies.md) |

### Saving

| I want to | API call | Chapter |
| --- | --- | --- |
| wait until the save is ready | [`lf.events.on`](../api/reference.md#lfeventson) | [Loading](03-loading.md) |
| keep a choice across saves | [`lf.save.data`](../api/reference.md#lfsavedata) | [Saving](13-saving.md) |

### Errors

| I want to | API call | Chapter |
| --- | --- | --- |
| see why a definition failed to load | [`lf.definitions.list`](../api/reference.md#lfdefinitionslist) | [When it doesn't work](19-troubleshooting.md) |
