# Living Fellows Modding Guide

Write, test and share a Lua add-on for Project Zomboid Build 42 single-player. [Build your first add-on](02-first-addon.md) or find a call for the job you have in mind. For help playing Living Fellows, see the [Field Manual](https://thorelvin.github.io/living-fellows/).

## How do I...

| I want to | API call | Chapter |
| --- | --- | --- |
| see when someone joins | [`lf.events.on`](18-reference.md#lfeventson) | [First add-on](02-first-addon.md) |
| wait until the save is ready | [`lf.events.on`](18-reference.md#lfeventson) | [Loading](03-loading.md) |
| bring in a stranger | [`lf.people.spawn`](18-reference.md#lfpeoplespawn) | [People](04-people.md) |
| find my stranger after a reload | [`lf.people.find`](18-reference.md#lfpeoplefind) | [People](04-people.md) |
| see who is in the party | [`lf.companions.list`](18-reference.md#lfcompanionslist) | [Saving](13-saving.md) |
| read a companion's current state | [`lf.companions.get`](18-reference.md#lfcompanionsget) | [People](04-people.md) |
| give a person one line to say | [`lf.people.say`](18-reference.md#lfpeoplesay) | [Talking](05-talking.md) |
| give the player a choice | [`lf.dialogue.define`](18-reference.md#lfdialoguedefine) | [Talking](05-talking.md) |
| start a conversation from my own menu | [`lf.dialogue.open`](18-reference.md#lfdialogueopen) | [Talking](05-talking.md) |
| make two people talk | [`lf.people.playScene`](18-reference.md#lfpeopleplayscene) | [Talking](05-talking.md) |
| see where a scene stopped | [`lf.people.sceneStatus`](18-reference.md#lfpeoplescenestatus) | [Recovery](14-recovery.md) |
| let a companion remember something | [`lf.companions.remember`](18-reference.md#lfcompanionsremember) | [Talking](05-talking.md) |
| send a companion somewhere | [`lf.companions.moveTo`](18-reference.md#lfcompanionsmoveto) | [Walking](06-moving.md) |
| give a stranger an escort | [`lf.people.escort`](18-reference.md#lfpeopleescort) | [Walking](06-moving.md) |
| see how an escort ended | [`lf.people.escortStatus`](18-reference.md#lfpeopleescortstatus) | [Walking](06-moving.md) |
| give a spot a name in a line | [`lf.places.describe`](18-reference.md#lfplacesdescribe) | [Places](07-places.md) |
| notice when the player enters a place | [`lf.places.watch`](18-reference.md#lfplaceswatch) | [Places](07-places.md) |
| clear a small arrival area | [`lf.places.clear`](18-reference.md#lfplacesclear) | [Places](07-places.md) |
| hold a house until someone gets there | [`lf.places.protect`](18-reference.md#lfplacesprotect) | [Places](07-places.md) |
| see what a companion can trade | [`lf.inventory.list`](18-reference.md#lfinventorylist) | [Trades](08-items.md) |
| swap items with a companion | [`lf.inventory.exchange`](18-reference.md#lfinventoryexchange) | [Trades](08-items.md) |
| check if an old trade went through | [`lf.inventory.status`](18-reference.md#lfinventorystatus) | [Trades](08-items.md) |
| give a camp a new job | [`lf.jobs.define`](18-reference.md#lfjobsdefine) | [Camp work](09-camp-work.md) |
| give companions something to do in a quiet moment | [`lf.downtime.define`](18-reference.md#lfdowntimedefine) | [Camp work](09-camp-work.md) |
| add an order to the menu | [`lf.orders.define`](18-reference.md#lfordersdefine) | [Camp work](09-camp-work.md) |
| put two people in a home | [`lf.groups.define`](18-reference.md#lfgroupsdefine) | [Households](10-groups.md) |
| give a player a job to follow in the Notebook | [`lf.quests.set`](18-reference.md#lfquestsset) | [Notebook and stories](11-stories.md) |
| offer a story on the new-world screen | [`lf.scenarios.define`](18-reference.md#lfscenariosdefine) | [Notebook and stories](11-stories.md) |
| have companions skip a marked zombie | [`lf.targets.define`](18-reference.md#lftargetsdefine) | [Zombies](12-zombies.md) |
| recognize people from another mod | [`lf.npcs.define`](18-reference.md#lfnpcsdefine) | [Zombies](12-zombies.md) |
| keep a choice across saves | [`lf.save.data`](18-reference.md#lfsavedata) | [Saving](13-saving.md) |
| see why a definition failed to load | [`lf.definitions.list`](18-reference.md#lfdefinitionslist) | [When it doesn't work](19-troubleshooting.md) |
