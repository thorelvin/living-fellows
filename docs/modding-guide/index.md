# Living Fellows Modding Guide

Write, test and share a Lua add-on for Project Zomboid Build 42 single-player. [Build your first add-on](02-first-addon.md) or find a call for the job you have in mind. For help playing Living Fellows, see the [Field Manual](https://thorelvin.github.io/living-fellows/).

## How do I...

### People

| I want to | API call | Since | Chapter |
| --- | --- | --- | --- |
| see when someone joins | [`lf.events.on`](18-reference.md#lfeventson) | 1.0 | [First add-on](02-first-addon.md) |
| bring in a stranger | [`lf.people.spawn`](18-reference.md#lfpeoplespawn) | 1.3 | [People](04-people.md) |
| find my stranger after a reload | [`lf.people.find`](18-reference.md#lfpeoplefind) | 1.3 | [People](04-people.md) |
| see who is in the party | [`lf.companions.list`](18-reference.md#lfcompanionslist) | 1.0 | [Saving](13-saving.md) |
| read a companion's current state | [`lf.companions.get`](18-reference.md#lfcompanionsget) | 1.0 | [People](04-people.md) |

### Talk

| I want to | API call | Since | Chapter |
| --- | --- | --- | --- |
| give a person one line to say | [`lf.people.say`](18-reference.md#lfpeoplesay) | 1.4 | [Talking](05-talking.md) |
| give the player a choice | [`lf.dialogue.define`](18-reference.md#lfdialoguedefine) | 1.4 | [Talking](05-talking.md) |
| add an action to a person's menu | [`lf.interactions.define`](18-reference.md#lfinteractionsdefine) | 1.3 | [Talking](05-talking.md) |
| start a conversation from my own menu | [`lf.dialogue.open`](18-reference.md#lfdialogueopen) | 1.4 | [Talking](05-talking.md) |
| make two people talk | [`lf.people.playScene`](18-reference.md#lfpeopleplayscene) | 1.4 | [Talking](05-talking.md) |
| see where a scene stopped | [`lf.people.sceneStatus`](18-reference.md#lfpeoplescenestatus) | 1.4 | [Recovery](14-recovery.md) |
| let a companion remember something | [`lf.companions.remember`](18-reference.md#lfcompanionsremember) | 1.4 | [Talking](05-talking.md) |

### Moving

| I want to | API call | Since | Chapter |
| --- | --- | --- | --- |
| send a companion somewhere | [`lf.companions.moveTo`](18-reference.md#lfcompanionsmoveto) | 1.4 | [Walking](06-moving.md) |
| give a stranger an escort | [`lf.people.escort`](18-reference.md#lfpeopleescort) | 1.4 | [Walking](06-moving.md) |
| see how an escort ended | [`lf.people.escortStatus`](18-reference.md#lfpeopleescortstatus) | 1.4 | [Walking](06-moving.md) |

### Places

| I want to | API call | Since | Chapter |
| --- | --- | --- | --- |
| give a spot a name in a line | [`lf.places.describe`](18-reference.md#lfplacesdescribe) | 1.4 | [Places](07-places.md) |
| find a house | [`lf.places.find`](18-reference.md#lfplacesfind) | 1.4 | [Places](07-places.md) |
| set out a place | [`lf.places.prepare`](18-reference.md#lfplacesprepare) | 1.4 | [Places](07-places.md) |
| notice when the player enters a place | [`lf.places.watch`](18-reference.md#lfplaceswatch) | 1.4 | [Places](07-places.md) |
| clear a small arrival area | [`lf.places.clear`](18-reference.md#lfplacesclear) | 1.4 | [Places](07-places.md) |
| hold a house until someone gets there | [`lf.places.protect`](18-reference.md#lfplacesprotect) | 1.4 | [Places](07-places.md) |

### Items

| I want to | API call | Since | Chapter |
| --- | --- | --- | --- |
| see what a companion can trade | [`lf.inventory.list`](18-reference.md#lfinventorylist) | 1.4 | [Trades](08-items.md) |
| swap items with a companion | [`lf.inventory.exchange`](18-reference.md#lfinventoryexchange) | 1.4 | [Trades](08-items.md) |
| check if an old trade went through | [`lf.inventory.status`](18-reference.md#lfinventorystatus) | 1.4 | [Trades](08-items.md) |
| write a letter the player can pick up | [`lf.notes.define`](18-reference.md#lfnotesdefine) | 1.4 | [Leave a note](08-items.md#leave-a-note) |

### Camp work

| I want to | API call | Since | Chapter |
| --- | --- | --- | --- |
| give a camp a new job | [`lf.jobs.define`](18-reference.md#lfjobsdefine) | 1.1 | [Camp work](09-camp-work.md) |
| give companions something to do in a quiet moment | [`lf.downtime.define`](18-reference.md#lfdowntimedefine) | 1.1 | [Camp work](09-camp-work.md) |
| add an order to the menu | [`lf.orders.define`](18-reference.md#lfordersdefine) | 1.3 | [Camp work](09-camp-work.md) |

### Stories

| I want to | API call | Since | Chapter |
| --- | --- | --- | --- |
| put two people in a home | [`lf.groups.define`](18-reference.md#lfgroupsdefine) | 1.4 | [Households](10-groups.md) |
| put a family in a house | [`lf.groups.place`](18-reference.md#lfgroupsplace) | 1.4 | [Households](10-groups.md) |
| let a stranger make a demand | [`lf.people.standoff`](18-reference.md#lfpeoplestandoff) | 1.4 | [Households](10-groups.md#give-a-warning-and-a-way-out) |
| give a player a job to follow in the Notebook | [`lf.quests.set`](18-reference.md#lfquestsset) | 1.4 | [Notebook and stories](11-stories.md) |
| offer a story after the world loads | [`lf.scenarios.define`](18-reference.md#lfscenariosdefine) | 1.4 | [Notebook and stories](11-stories.md) |

### Zombies

| I want to | API call | Since | Chapter |
| --- | --- | --- | --- |
| have companions skip a marked zombie | [`lf.targets.define`](18-reference.md#lftargetsdefine) | 1.3 | [Zombies](12-zombies.md) |
| recognize people from another mod | [`lf.npcs.define`](18-reference.md#lfnpcsdefine) | 1.4 | [Zombies](12-zombies.md) |

### Saving

| I want to | API call | Since | Chapter |
| --- | --- | --- | --- |
| wait until the save is ready | [`lf.events.on`](18-reference.md#lfeventson) | 1.0 | [Loading](03-loading.md) |
| keep a choice across saves | [`lf.save.data`](18-reference.md#lfsavedata) | 1.4 | [Saving](13-saving.md) |

### Errors

| I want to | API call | Since | Chapter |
| --- | --- | --- | --- |
| see why a definition failed to load | [`lf.definitions.list`](18-reference.md#lfdefinitionslist) | 1.4 | [When it doesn't work](19-troubleshooting.md) |
