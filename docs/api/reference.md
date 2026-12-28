# Living Fellows add-on API reference

Generated from SCApiDescriptor.lua.

## How to read this reference

**Available since** gives the first API version with that entry. **Present on handles declaring** gives the API versions an add-on can declare to see it on its handle. A `?` marks an optional value.

A refused action returns `nil` or `false`, followed by a reason and, when it points to an input, a `fieldPath` such as `members[1].kit[2]`. A read may return a bare `nil` when there is no result. Look for reasons in the call's returns and in any record it returns or reports.

**Audience: owner** means only the add-on that owns the request or record can receive that event.

See [Timing and recovery](timing.md) for call order and saved state.

## What each API version added

### API 1.0

**Calls**. [`API.addon`](#apiaddon), [`API.addons`](#apiaddons), [`API.supports`](#apisupports), [`lf.companions.get`](#lfcompanionsget), [`lf.companions.list`](#lfcompanionslist), [`lf.events.off`](#lfeventsoff), [`lf.events.on`](#lfeventson), [`lf.isActive`](#lfisactive), [`lf.save.section`](#lfsavesection), [`lf.tasks.every`](#lftasksevery), [`lf.voice.define`](#lfvoicedefine), [`lf.voice.extend`](#lfvoiceextend), [`lf.voice.say`](#lfvoicesay)

**Events**. [`companion.died`](#companiondied), [`companion.left`](#companionleft), [`companion.recruited`](#companionrecruited), [`game.ready`](#gameready), [`order.changed`](#orderchanged), [`trip.departed`](#tripdeparted), [`trip.returned`](#tripreturned)

### API 1.1

**Calls**. [`lf.camp.get`](#lfcampget), [`lf.downtime.define`](#lfdowntimedefine), [`lf.jobs.define`](#lfjobsdefine)

**Events**. [`activity.finished`](#activityfinished), [`activity.started`](#activitystarted), [`job.finished`](#jobfinished), [`job.started`](#jobstarted)

### API 1.2

**Calls**. [`lf.folk.define`](#lffolkdefine), [`lf.supplies.define`](#lfsuppliesdefine)

**Events**. [`folk.met`](#folkmet), [`folk.recruited`](#folkrecruited)

### API 1.3

**Calls**. [`lf.behaviors.define`](#lfbehaviorsdefine), [`lf.companions.adjust`](#lfcompanionsadjust), [`lf.companions.sendAway`](#lfcompanionssendaway), [`lf.companions.zombify`](#lfcompanionszombify), [`lf.interactions.define`](#lfinteractionsdefine), [`lf.orders.define`](#lfordersdefine), [`lf.people.find`](#lfpeoplefind), [`lf.people.get`](#lfpeopleget), [`lf.people.setCanRecruit`](#lfpeoplesetcanrecruit), [`lf.people.spawn`](#lfpeoplespawn), [`lf.people.spawnStatus`](#lfpeoplespawnstatus), [`lf.targets.define`](#lftargetsdefine), [`lf.timedActions.define`](#lftimedactionsdefine)

**Events**. [`person.died`](#persondied), [`person.left`](#personleft), [`spawn.finished`](#spawnfinished)

### API 1.4

**Calls**. [`lf.companions.emote`](#lfcompanionsemote), [`lf.companions.moveStatus`](#lfcompanionsmovestatus), [`lf.companions.moveTo`](#lfcompanionsmoveto), [`lf.companions.order`](#lfcompanionsorder), [`lf.companions.remember`](#lfcompanionsremember), [`lf.companions.stopMove`](#lfcompanionsstopmove), [`lf.definitions.get`](#lfdefinitionsget), [`lf.definitions.list`](#lfdefinitionslist), [`lf.dialogue.define`](#lfdialoguedefine), [`lf.dialogue.open`](#lfdialogueopen), [`lf.folk.get`](#lffolkget), [`lf.groups.define`](#lfgroupsdefine), [`lf.groups.get`](#lfgroupsget), [`lf.groups.place`](#lfgroupsplace), [`lf.inventory.exchange`](#lfinventoryexchange), [`lf.inventory.list`](#lfinventorylist), [`lf.inventory.status`](#lfinventorystatus), [`lf.notes.create`](#lfnotescreate), [`lf.notes.define`](#lfnotesdefine), [`lf.notes.readAt`](#lfnotesreadat), [`lf.npcs.define`](#lfnpcsdefine), [`lf.npcs.status`](#lfnpcsstatus), [`lf.people.escort`](#lfpeopleescort), [`lf.people.escortStatus`](#lfpeopleescortstatus), [`lf.people.leave`](#lfpeopleleave), [`lf.people.playScene`](#lfpeopleplayscene), [`lf.people.say`](#lfpeoplesay), [`lf.people.sceneStatus`](#lfpeoplescenestatus), [`lf.people.standoff`](#lfpeoplestandoff), [`lf.people.standoffStatus`](#lfpeoplestandoffstatus), [`lf.people.stopEscort`](#lfpeoplestopescort), [`lf.people.stopScene`](#lfpeoplestopscene), [`lf.people.stopStandoff`](#lfpeoplestopstandoff), [`lf.places.clear`](#lfplacesclear), [`lf.places.clearStatus`](#lfplacesclearstatus), [`lf.places.describe`](#lfplacesdescribe), [`lf.places.find`](#lfplacesfind), [`lf.places.prepare`](#lfplacesprepare), [`lf.places.prepareStatus`](#lfplacespreparestatus), [`lf.places.protect`](#lfplacesprotect), [`lf.places.protectStatus`](#lfplacesprotectstatus), [`lf.places.release`](#lfplacesrelease), [`lf.places.unwatch`](#lfplacesunwatch), [`lf.places.watch`](#lfplaceswatch), [`lf.player.hurt`](#lfplayerhurt), [`lf.player.think`](#lfplayerthink), [`lf.quests.finish`](#lfquestsfinish), [`lf.quests.get`](#lfquestsget), [`lf.quests.list`](#lfquestslist), [`lf.quests.remove`](#lfquestsremove), [`lf.quests.set`](#lfquestsset), [`lf.save.data`](#lfsavedata), [`lf.scenarios.current`](#lfscenarioscurrent), [`lf.scenarios.define`](#lfscenariosdefine)

**Events**. [`clear.finished`](#clearfinished), [`dialogue.closed`](#dialogueclosed), [`escort.finished`](#escortfinished), [`inventory.transferred`](#inventorytransferred), [`move.finished`](#movefinished), [`move.reached`](#movereached), [`note.read`](#noteread), [`place.entered`](#placeentered), [`place.found`](#placefound), [`quest.dropped`](#questdropped), [`relationship.changed`](#relationshipchanged), [`scenario.started`](#scenariostarted), [`scene.finished`](#scenefinished), [`standoff.finished`](#standofffinished)

## Properties

### `API.deprecated`

Available since API 1.0.

**Type**

`table`

### `API.version`

Available since API 1.0.

**Type**

`string`

**Value**

`1.4`

### `lf.behaviors`

Available since API 1.3.

**Type**

`BehaviorHandle`

### `lf.camp`

Available since API 1.1.

**Present on handles declaring**

`1.0`

**Type**

`CampHandle`

### `lf.companions`

Available since API 1.0.

**Type**

`CompanionHandle`

### `lf.definitions`

Available since API 1.4.

**Type**

`DefinitionHandle`

### `lf.dialogue`

Available since API 1.4.

**Type**

`DialogueHandle`

### `lf.downtime`

Available since API 1.1.

**Present on handles declaring**

`1.0`

**Type**

`DowntimeHandle`

### `lf.events`

Available since API 1.0.

**Type**

`EventHandle`

### `lf.folk`

Available since API 1.2.

**Present on handles declaring**

`1.0`

**Type**

`FolkHandle`

### `lf.groups`

Available since API 1.4.

**Type**

`GroupHandle`

### `lf.interactions`

Available since API 1.3.

**Type**

`InteractionHandle`

### `lf.inventory`

Available since API 1.4.

**Type**

`InventoryHandle`

### `lf.jobs`

Available since API 1.1.

**Present on handles declaring**

`1.0`

**Type**

`JobHandle`

### `lf.notes`

Available since API 1.4.

**Type**

`NoteHandle`

### `lf.npcs`

Available since API 1.4.

**Type**

`NpcHandle`

### `lf.orders`

Available since API 1.3.

**Type**

`OrderHandle`

### `lf.people`

Available since API 1.3.

**Type**

`PeopleHandle`

### `lf.places`

Available since API 1.4.

**Type**

`PlaceHandle`

### `lf.player`

Available since API 1.4.

**Type**

`PlayerHandle`

### `lf.quests`

Available since API 1.4.

**Type**

`QuestHandle`

### `lf.save`

Available since API 1.0.

**Type**

`SaveHandle`

### `lf.scenarios`

Available since API 1.4.

**Type**

`ScenarioHandle`

### `lf.supplies`

Available since API 1.2.

**Present on handles declaring**

`1.0`

**Type**

`SupplyHandle`

### `lf.targets`

Available since API 1.3.

**Type**

`TargetHandle`

### `lf.tasks`

Available since API 1.0.

**Type**

`Tasks`

### `lf.timedActions`

Available since API 1.3.

**Type**

`TimedActionHandle`

### `lf.voice`

Available since API 1.0.

**Type**

`VoiceHandle`

## Functions

### `API.addon`

Available since API 1.0.

**Arguments**

- `definition:AddonDefinition`

**Returns**

- `lf:AddonHandle|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `addon_definition_invalid`
- `addon_id_invalid`
- `addon_id_taken`
- `addon_name_invalid`
- `addon_version_invalid`
- `addon_api_invalid`
- `api_version_unsupported`
- `text_key_not_found`

**When it answers**

Final when the call returns. The handle collects registrations before the world starts.

**How long it lasts**

Session only. Register the add-on at file load.

### `API.addons`

Available since API 1.0.

**Arguments**

None.

**Returns**

- `addons:AddonSummary[]`

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Read again for the current registrations.

**Reasons**

This call returns no reason.

### `API.supports`

Available since API 1.0.

**Arguments**

- `requested:string`

**Returns**

- `supported:boolean`

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Support describes the loaded Living Fellows version.

**Reasons**

This call returns no reason.

### `lf.behaviors.define`

Available since API 1.3.

**Arguments**

- `definition:BehaviorDefinition`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `behavior_invalid`
- `behavior_taken`
- `behavior_limit_reached`

**Detail**

Defines a bounded idle or routine decision. Living Fellows owns priority, interruption and the native queue.

**When it answers**

Queued until the world starts.

**How long it lasts**

Registered for the session.

### `lf.camp.get`

Available since API 1.1.

**Arguments**

None.

**Present on handles declaring**

`1.0`

**Returns**

- `snapshot:CampSnapshot|nil`

**Detail**

Returns a fresh copy of the active camp. Inactive handles and sessions without an active camp return nil.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Read again for current camp state.

**Reasons**

This call returns no reason.

### `lf.companions.adjust`

Available since API 1.3.

**Reasons added in 1.4**

- `relationship_limit_reached`

**API 1.4 behavior**

Trust and bond each have a saved daily change budget of ten per companion. The result reports measured deltas.

**Arguments**

- `id:string`
- `changes:CompanionAdjustment`

**Returns**

- `measured:CompanionAdjustment|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `companion_not_found`
- `companion_unavailable`
- `adjustment_invalid`
- `skill_cooldown`

**Detail**

Returns measured deltas after the normal health, need and perk limits. A failed native change follows the checked rollback. A changed perk can change once per person per game day.

**When it answers**

Final when the call returns.

**How long it lasts**

Saved with the world. Verified changes are saved with the person.

### `lf.companions.emote`

Available since API 1.4.

**Arguments**

- `id:string`
- `name:EmoteName`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `companion_not_found`
- `companion_unavailable`
- `emote_invalid`
- `danger_nearby`
- `companion_busy`
- `emote_refused`

**Detail**

Plays a stock emote when the person is still and safe.

**When it answers**

Final when the call returns.

**How long it lasts**

Session only. The emote is transient.

### `lf.companions.get`

Available since API 1.0.

**Arguments**

- `id:string`

**Returns**

- `snapshot:CompanionSnapshot|nil`

**Detail**

Reads the full companion state. A measured 16-companion batch averaged 4.44 ms in the stock Kahlua harness. Read after an event or on a slow interval.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Read again for current companion state.

**Reasons**

This call returns no reason.

### `lf.companions.list`

Available since API 1.0.

**Arguments**

None.

**Returns**

- `ids:string[]`

**Detail**

Returns a fresh sorted list of recruited companion IDs. Inactive handles return an empty list.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Read again for the current roster.

**Reasons**

This call returns no reason.

### `lf.companions.moveStatus`

Available since API 1.4.

**Arguments**

- `handle:string`

**Returns**

- `outcome:MoveOutcome|nil`
- `reason?:string`
- `point?:number`
- `round?:number`

**Reasons**

- `api_unavailable`
- `move_not_found`

**Detail**

Point and round are one-based. An ended move can report order_changed, companion_lost, addon_disabled, move_stopped, no_path or move_timed_out.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Pending move or one of the last 32 session endings.

### `lf.companions.moveTo`

Available since API 1.4.

**Arguments**

- `id:string`
- `target:ExactMapPoint|CompanionRoute`
- `onFinished?:function(MoveFinished)`

**Returns**

- `handle:string|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `companion_not_found`
- `companion_unavailable`
- `move_invalid`
- `companion_busy`
- `danger_nearby`
- `destination_invalid`
- `move_refused`

**Detail**

Moves a loaded companion with a standing order along a point or route. A newer command or disabling the owner ends it. Arrival leaves the companion on Stay. During a scene the answer is companion_busy.

**When it answers**

Starts now. Reports on a later update. About once per second. Read the callback, move.finished or moveStatus.

**How long it lasts**

Session only. Active moves and the last 32 endings.

### `lf.companions.order`

Available since API 1.4.

**Arguments**

- `id:string`
- `name:BuiltinCompanionOrder`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `companion_not_found`
- `companion_unavailable`
- `companion_busy`
- `order_invalid`
- `order_refused`

**Detail**

Issues Follow, Stay, Guard or Regroup through ordinary companion commands. During a scene the answer is companion_busy.

**When it answers**

Final when the call returns.

**How long it lasts**

Saved with the world. Uses the ordinary saved order.

### `lf.companions.remember`

Available since API 1.4.

**Arguments**

- `id:string`
- `text:Text`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `companion_not_found`
- `companion_unavailable`
- `memory_invalid`

**Detail**

Keeps up to eight memories from this add-on per recruited companion. Repeating the same text moves it to the newest position. Text is limited to 189 bytes and resolved in the player's language when called. The journal shows the text and Talk gives untold story memories priority.

**When it answers**

Final when the call returns.

**How long it lasts**

Saved with the world. The text survives removal of the add-on.

### `lf.companions.sendAway`

Available since API 1.3.

**Arguments**

- `id:string`
- `reason?:string`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `companion_not_found`
- `companion_unavailable`
- `send_away_invalid`

**Detail**

The optional reason is private printable text up to 120 UTF-8 bytes. The event reason is sent_away.

**When it answers**

Starts now. Reports on a later update. Dismissal finishes through companion.left after departure.

**How long it lasts**

Saved with the world. A departure in progress is saved with the person.

### `lf.companions.stopMove`

Available since API 1.4.

**Arguments**

- `handle:string`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `move_not_found`

**Detail**

Ends the owner's active move. If the move still owns the order it gives Stay.

**When it answers**

The finish callback runs before the call returns. move.finished is queued for later delivery.

**How long it lasts**

Session only. The last 32 endings are readable.

### `lf.companions.zombify`

Available since API 1.3.

**Arguments**

- `id:string`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `zombify_unavailable`

**Detail**

The sandbox must allow reanimation. One transformation may start per in-game hour.

**When it answers**

Starts now. Reports on a later update. The native injury is accepted before return. Death follows through the normal update and companion.died.

**How long it lasts**

Saved with the world. An accepted injury can be resumed after reload.

### `lf.definitions.get`

Available since API 1.4.

**Arguments**

- `kind:DefinitionKind`
- `name:Name|string`

**Returns**

- `row:DefinitionStatus|nil`
- `reason?:string`

**Reasons**

- `definition_not_found`

**Detail**

Returns a copy. If several attempts use the same name, prefers the one that holds it. For voice.extend use the topic. Available at file load and when the add-on is inactive or disabled.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Read again after seal or disablement. The ledger is rebuilt at file load.

### `lf.definitions.list`

Available since API 1.4.

**Arguments**

None.

**Returns**

- `rows:DefinitionStatus[]`

**Detail**

One copy per define or extend call in call order. Keeps at most 64 immediate refusals per add-on. Available at file load and when the add-on is inactive or disabled.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Read again after seal or disablement. The ledger is rebuilt at file load.

**Reasons**

This call returns no reason.

### `lf.dialogue.define`

Available since API 1.4.

**Arguments**

- `definition:DialogueDefinition`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `dialogue_invalid`
- `dialogue_taken`
- `dialogue_limit_reached`
- `text_key_not_found`

**Detail**

Define up to 16 conversations and four Talk topics per add-on. Up to 16 topics bind across all add-ons. A refused topic leaves its conversation ready with the topic reason and fieldPath.

**When it answers**

Queued until the world starts.

**How long it lasts**

Registered for the session.

### `lf.dialogue.open`

Available since API 1.4.

**Arguments**

- `id:string`
- `name:Name`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `dialogue_busy`
- `dialogue_not_found`
- `person_not_found`
- `person_unavailable`
- `person_too_far`
- `danger_nearby`

**Detail**

Available for a companion or the add-on's own eligible stranger or Folk. The player and speaker must be on the same floor and within 16 metres. Only one conversation can be held at once.

**When it answers**

Final when the call returns. Opens the conversation before return. Its later close queues dialogue.closed.

**How long it lasts**

Session only. The open conversation and current node.

### `lf.downtime.define`

Available since API 1.1.

**Present on handles declaring**

`1.0`

**Arguments**

- `definition:DowntimeDefinition`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `downtime_name_invalid`
- `downtime_name_taken`
- `downtime_family_invalid`
- `pose_not_found`
- `pose_unavailable`
- `downtime_definition_invalid`
- `text_key_not_found`

**Detail**

Living Fellows manages selection, safe approach, interruption and per-companion cooldown. Use definitions.get to check it at game.ready.

**When it answers**

Queued until the world starts.

**How long it lasts**

Registered for the session.

### `lf.events.off`

Available since API 1.0.

**Arguments**

- `event:string`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `event_not_public`

**When it answers**

Final when the call returns. The subscription is removed before return.

**How long it lasts**

Session only. Until subscribed again.

### `lf.events.on`

Available since API 1.0.

**Arguments**

- `event:string`
- `fn:function(EventPayload)`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `event_not_public`
- `event_callback_invalid`
- `addon_disabled`

**Detail**

Registering again replaces this add-on's listener for the event.

**When it answers**

Final when the call returns. The listener attaches at seal or immediately after seal. Future events arrive on a later scheduler slice.

**How long it lasts**

Session only. Until replaced, removed, disabled or reloaded.

### `lf.folk.define`

Available since API 1.2.

**Present on handles declaring**

`1.0`

**API 1.4 behavior**

Placed definitions wait for their own home and use a separate placement pass. They appear once per world.

**Arguments**

- `definition:FolkDefinition`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `folk_definition_invalid`
- `folk_name_taken`
- `folk_limit_reached`
- `text_key_not_found`

**Detail**

Defines a Strange Folk. Up to 32 bind in add-on ID order and share the stock spawn pool. Use definitions.get to check it at game.ready.

**When it answers**

Queued until the world starts.

**How long it lasts**

Registered for the session. The Folk story state is saved separately.

### `lf.folk.get`

Available since API 1.4.

**Arguments**

- `name:Name`

**Returns**

- `folk:FolkStatus|nil`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `folk_not_found`

**Detail**

Reads a detached copy of the caller's own Folk state by local name.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. The saved story stage and terminal state are readable when the definition is present.

### `lf.groups.define`

Available since API 1.4.

**Arguments**

- `definition:GroupDefinition`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `group_definition_invalid`
- `group_name_taken`
- `group_limit_reached`
- `text_key_not_found`

**Detail**

Defines a household or bandit camp with one to four members. Each add-on can define four and all add-ons together can define sixteen. Each group forms at most once in a world. Unrecruited group members retire when unseen after removal.

**When it answers**

Queued until the world starts.

**How long it lasts**

Registered for the session. The group's world history is saved.

### `lf.groups.get`

Available since API 1.4.

**Arguments**

- `name:Name`

**Returns**

- `group:GroupStatus|nil`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `group_not_found`

**Detail**

Reads a detached copy of the caller's group. An unspawned group past its last day reads retired.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. The saved state of the group and its members can be read again.

### `lf.groups.place`

Available since API 1.4.

**Arguments**

- `name:Name`
- `id:string`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `group_not_found`
- `place_invalid`
- `place_taken`
- `group_already_created`
- `group_limit_reached`

**Detail**

Chooses a building for the calling add-on's manual group. Before the group is created, a different building can replace a home that is blocked for its owner or can no longer be found. Its people appear when the player is near the loaded building and their squares are reachable and out of sight.

**When it answers**

Starts now. Reports on a later update. Read groups.get for the group's status and home.

**How long it lasts**

Saved with the world. The assigned home and the group's once-per-world history persist.

### `lf.interactions.define`

Available since API 1.3.

**Arguments**

- `definition:InteractionDefinition`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `interaction_invalid`
- `interaction_taken`
- `interaction_limit_reached`
- `text_key_not_found`

**Detail**

Allows up to four definitions per add-on. Up to 16 bind in add-on ID order. Entries appear on companions and that add-on's own strangers or Folk under a submenu with its registered display name.

**When it answers**

Queued until the world starts.

**How long it lasts**

Registered for the session.

### `lf.inventory.exchange`

Available since API 1.4.

**Arguments**

- `id:string`
- `request:InventoryExchange`

**Returns**

- `receipt:Name|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `companion_not_found`
- `companion_unavailable`
- `exchange_invalid`
- `receipt_conflict`
- `receipt_limit_reached`
- `exchange_busy`
- `pending`
- `items_missing`
- `companion_too_far`
- `danger_nearby`
- `inventory_full`
- `exchange_failed`

**Detail**

Moves the whole request or puts the items back. Repeat a committed receipt with the same person and item lists to read it without moving items again.

**When it answers**

Final when the call returns unless recovery is pending. A successful transfer queues inventory.transferred. If it returns pending, check inventory.status for recovery.

**How long it lasts**

Saved with the world. Receipts survive reload and removal, subject to retention limits.

### `lf.inventory.list`

Available since API 1.4.

**Arguments**

- `id:string`

**Returns**

- `items:ItemCount[]|nil`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `companion_not_found`
- `companion_unavailable`

**Detail**

Lists exact script item types and counts from the companion's exchangeable inventory. Equipped or protected items and containers with contents can be excluded.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Inventory contents can change after the read.

### `lf.inventory.status`

Available since API 1.4.

**Arguments**

- `receipt:Name`

**Returns**

- `state:ReceiptState`
- `reason?:string`

**Reasons**

- `api_unavailable`

**Detail**

Returns unknown when no receipt is available. A pending receipt can become rolled_back.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Read again while recovery is pending. The receipt is saved.

### `lf.isActive`

Available since API 1.0.

**Arguments**

None.

**Returns**

- `active:boolean`

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. The handle can become inactive as world or add-on state changes.

**Reasons**

This call returns no reason.

### `lf.jobs.define`

Available since API 1.1.

**Present on handles declaring**

`1.0`

**Arguments**

- `definition:JobDefinition`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `job_name_invalid`
- `job_name_taken`
- `job_affinity_invalid`
- `job_definition_invalid`
- `job_limit_invalid`
- `text_key_not_found`

**Detail**

Defines a camp job under the add-on's namespace. Use definitions.get to check it at game.ready.

**When it answers**

Queued until the world starts.

**How long it lasts**

Registered for the session.

### `lf.notes.create`

Available since API 1.4.

**Arguments**

- `name:Name`

**Returns**

- `item:InventoryItem|nil`
- `reason?:string`

**Reasons**

- `note_not_found`
- `note_not_ready`
- `api_unavailable`

**Detail**

Creates one new copy of a note in no container. You can create more than one copy.

**When it answers**

Final when the call returns. Available from game.ready.

**How long it lasts**

Saved with the world. Once placed, the copy keeps its text and appearance even without the add-on.

### `lf.notes.define`

Available since API 1.4.

**Arguments**

- `definition:NoteDefinition`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `note_invalid`
- `note_taken`
- `note_limit_reached`
- `text_key_not_found`
- `api_sealed`
- `api_unavailable`

**Detail**

Registers a note under the add-on's local name. Allows 64 per add-on and 256 overall. Check definitions.get with kind note at game.ready.

**When it answers**

Queued until the world starts.

**How long it lasts**

Registered for the session. Created items keep their own text with the world.

### `lf.notes.readAt`

Available since API 1.4.

**Arguments**

- `name:Name`

**Returns**

- `gameHour:number|nil`
- `reason?:string`

**Reasons**

- `note_not_found`
- `api_unavailable`

**Detail**

Returns the world age in hours when Living Fellows first noticed the player had read a copy. Returns nil before a reading is recorded.

**When it answers**

Final when the call returns. Living Fellows checks for new readings in bounded pulses after game.ready.

**How long it lasts**

Saved with the world. All copies of this add-on's note share one record.

### `lf.npcs.define`

Available since API 1.4.

**Arguments**

- `definition:NpcDefinition`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `npc_invalid`
- `npc_name_taken`
- `npc_limit_reached`

**Detail**

Recognizes a zombie-bodied kind by mod data. Allows two definitions per add-on and eight overall.

**When it answers**

Queued until the world starts.

**How long it lasts**

Registered for the session.

### `lf.npcs.status`

Available since API 1.4.

**Arguments**

- `name:Name`

**Returns**

- `counts:NpcStatus|nil`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `npc_not_found`

**Detail**

Reads the counts of observed neutral and hostile bodies for the caller's definition.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Recognition and retaliation counts are session state.

### `lf.orders.define`

Available since API 1.3.

**Arguments**

- `definition:OrderDefinition`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `order_invalid`
- `order_taken`
- `order_limit_reached`
- `text_key_not_found`

**Detail**

Defines an order for a person or ground menu. A rejected intent leaves the current order in place. All squad members must prepare successfully before a group order commits.

**When it answers**

Queued until the world starts.

**How long it lasts**

Registered for the session.

### `lf.people.escort`

Available since API 1.4.

**Arguments**

- `id:string`
- `target:EscortTarget`
- `onFinished?:function(EscortFinished)`

**Returns**

- `handle:string|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `person_not_found`
- `person_unavailable`
- `person_busy`
- `escort_invalid`
- `escort_refused`

**Detail**

Lets the caller's stranger follow as an escorted person. Arrival requires both people on foot inside the target circle, and waits for a scene with that person to end. A missing owner ends it quietly.

**When it answers**

Starts now. Reports on a later update. About once per second. Read the callback, escort.finished or escortStatus.

**How long it lasts**

Saved with the world. An active escort survives reload without its callback. The world keeps up to 32 escort and 32 standoff results per add-on, with a shared limit of 320 results.

### `lf.people.escortStatus`

Available since API 1.4.

**Arguments**

- `handle:string`

**Returns**

- `outcome:EscortOutcome|nil`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `escort_not_found`

**Detail**

Reads status for the caller's own escort. It is pending while the person is still loading after a reload.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. The world keeps up to 32 escort and 32 standoff results per add-on, with a shared limit of 320 results.

### `lf.people.find`

Available since API 1.3.

**Arguments**

- `key:Name`

**Returns**

- `id:string|nil`
- `fate?:PersonFate`

**Detail**

Locates the calling add-on's named person, including an accepted arrival still in progress. A finished person's last fate is left or died.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. A saved named person's arrival or last known fate can be read again.

**Reasons**

This call returns no reason.

### `lf.people.get`

Available since API 1.3.

**Arguments**

- `id:string`

**Returns**

- `person:PersonSnapshot|nil`

**Detail**

Returns a fresh snapshot of a companion, a spawned add-on stranger or an add-on Folk member. A neutral person's order, activity and camp role are absent.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Read again for current person state.

**Reasons**

This call returns no reason.

### `lf.people.leave`

Available since API 1.4.

**Arguments**

- `id:string`

**Returns**

- `accepted:true|nil`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `person_not_found`
- `person_unavailable`
- `person_busy`

**Detail**

Recruitment closes while the stranger leaves. The event reason is addon_leave.

**When it answers**

Starts now. Reports on a later update. The stranger leaves when unseen. Read person.left or find by their saved key.

**How long it lasts**

Saved with the world. Departure is saved with the person.

### `lf.people.playScene`

Available since API 1.4.

**Arguments**

- `scene:Scene`
- `onFinished?:function(SceneFinished)`

**Returns**

- `handle:string|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `scene_invalid`
- `person_not_found`
- `person_unavailable`
- `person_busy`
- `danger_nearby`
- `person_too_far`
- `player_unavailable`
- `player_too_far`
- `scene_limit_reached`

**Detail**

Runs copied beats for companions and your own strangers and Folk. They stop and stay until the scene ends, then carry on with the same order. The player's order to one of them or their group ends it. Someone on the way somewhere gives person_busy: on a moveTo route, also at its stops, or on the player's Move here. At most four scenes can run across add-ons. People must start within 12 metres of the first named person in alphabetical order, and the player within 20 metres of someone on the same floor.

**When it answers**

Starts now. Reports on a later update. The first beat plays on a later update. Read the callback, scene.finished or sceneStatus.

**How long it lasts**

Session only. An active scene and its recent endings are gone after reload.

### `lf.people.say`

Available since API 1.4.

**Arguments**

- `id:string`
- `text:Text`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `person_not_found`
- `person_unavailable`
- `person_busy`
- `speech_cooldown`
- `say_invalid`

**Detail**

Speaks exact text of up to 189 bytes for a companion or your own stranger or Folk. Danger is allowed. A displayed line or an active scene can refuse the request.

**When it answers**

Final when the call returns.

**How long it lasts**

Session only. The line remains overhead for its display time.

### `lf.people.sceneStatus`

Available since API 1.4.

**Arguments**

- `handle:string`

**Returns**

- `outcome:SceneOutcome|nil`
- `reason?:string`
- `beat?:number`

**Reasons**

- `api_unavailable`
- `scene_not_found`

**Detail**

Reads the caller's scene and the number of the last beat played. That is one less than from before the first one.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Reads active scenes and the last 32 endings per add-on in this session.

### `lf.people.setCanRecruit`

Available since API 1.3.

**Arguments**

- `key:Name`
- `callback:function(PersonRecruitContext):boolean`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `can_recruit_invalid`
- `can_recruit_limit_reached`
- `person_not_found`
- `person_unavailable`

**Detail**

Sets the check for an exact guarded stranger or pending request. Talk matches the check to the restored identity. Up to 64 named checks per add-on.

**When it answers**

Final when the call returns. Runtime replacement is immediate. A file-load check binds at world start.

**How long it lasts**

Session only. Re-register callbacks at file load for saved people.

### `lf.people.spawn`

Available since API 1.3.

**API 1.4 behavior**

An optional clear prepares the arrival site first. Visible or chasing zombies remain, and the spawn still needs a safe square. The current world limit is four add-on strangers across add-ons. With appear, at can give a building ID as place and optionally a room name. The chosen room square must be loaded, clear, reachable and out of sight. A sealed room can fall back to the nearest suitable room. If no square qualifies, the call returns square_unsafe.

**Arguments**

- `request:PersonSpawnRequest`

**Returns**

- `handle:number|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `spawn_invalid`
- `spawn_limit_reached`
- `companion_limit_reached`
- `spawn_key_taken`
- `square_unavailable`
- `square_unsafe`
- `bridge_unavailable`
- `multiplayer_unsupported`
- `spawn_interrupted`
- `text_key_not_found`

**Detail**

Two people can't arrive on the same square at the same time: the second gets square_unsafe. Four requests may be pending globally and two per add-on. Named people allow up to 64 keys per add-on. At most four add-on strangers exist at once, all add-ons together, and they count toward the companion cap.

**When it answers**

Starts now. Reports on a later update. Arrival is reported by spawn.finished and spawnStatus.

**How long it lasts**

Saved with the world. Pending requests and the last 64 finished requests persist. Callback closures are not saved.

### `lf.people.spawnStatus`

Available since API 1.3.

**Arguments**

- `handle:number`

**Returns**

- `status:SpawnStatus`
- `idOrReason?:string`

**Reasons**

- `api_unavailable`
- `spawn_not_found`
- `spawn_invalid`
- `spawn_interrupted`
- `square_unsafe`
- `companion_limit_reached`
- `bridge_unavailable`

**Detail**

Checks a retained request from the calling add-on. Pending has no second value. Spawned returns the exact person ID and failed returns a reason.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Pending requests and the last 64 finished requests are saved.

### `lf.people.standoff`

Available since API 1.4.

**Arguments**

- `ids:string[]`
- `demand:StandoffDemand`
- `onFinished?:function(StandoffFinished)`

**Returns**

- `handle:string|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `person_not_found`
- `person_unavailable`
- `person_busy`
- `standoff_invalid`
- `player_too_far`
- `standoff_busy`

**Detail**

Challenges the player with one to four distinct strangers the add-on brought in. At least one must be within 30 metres on the player's floor. The player can pay, refuse, flee or fight. Missing owners' strangers retire.

**When it answers**

Starts now. Reports on a later update. About once per second for ongoing checks. Read the callback, standoff.finished or standoffStatus.

**How long it lasts**

Saved with the world. An active standoff survives reload without its callback. The world keeps up to 32 escort and 32 standoff results per add-on, with a shared limit of 320 results.

### `lf.people.standoffStatus`

Available since API 1.4.

**Arguments**

- `handle:string`

**Returns**

- `outcome:StandoffOutcome|nil`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `standoff_not_found`

**Detail**

Reads status for the caller's own scene. It is pending while its people are still loading after a reload.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. The world keeps up to 32 escort and 32 standoff results per add-on, with a shared limit of 320 results.

### `lf.people.stopEscort`

Available since API 1.4.

**Arguments**

- `handle:string`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `escort_not_found`

**Detail**

Ends the owner's active escort as interrupted. A seated person is released when on foot.

**When it answers**

The finish callback runs before the call returns. escort.finished is queued for later delivery.

**How long it lasts**

Saved with the world. The world keeps up to 32 escort and 32 standoff results per add-on, with a shared limit of 320 results.

### `lf.people.stopScene`

Available since API 1.4.

**Arguments**

- `handle:string`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `scene_not_found`

**Detail**

Interrupts the caller's active scene with scene_stopped.

**When it answers**

The finish callback runs before the call returns. scene.finished is queued for later delivery.

**How long it lasts**

Session only. The last 32 endings per add-on are readable.

### `lf.people.stopStandoff`

Available since API 1.4.

**Arguments**

- `handle:string`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `standoff_not_found`

**Detail**

Interrupts an owned scene and releases its people.

**When it answers**

The finish callback runs before the call returns. standoff.finished is queued for later delivery.

**How long it lasts**

Saved with the world. The world keeps up to 32 escort and 32 standoff results per add-on, with a shared limit of 320 results.

### `lf.places.clear`

Available since API 1.4.

**Arguments**

- `area:ClearArea`
- `onFinished?:function(ClearFinished)`

**Returns**

- `handle:string|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `clear_invalid`
- `clear_busy`
- `clear_limit_reached`
- `area_unavailable`

**Detail**

Makes a bounded sweep of loaded squares. Visible or chasing zombies are left alone. One clear per add-on can run at a time, with ten starts per game day.

**When it answers**

Starts now. Reports on a later update. The clear steps about ten times per second. Read the callback, clear.finished or clearStatus.

**How long it lasts**

Session only. The clear, limit and last 32 endings.

### `lf.places.clearStatus`

Available since API 1.4.

**Arguments**

- `handle:string`

**Returns**

- `outcome:ClearOutcome|nil`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `clear_not_found`

**Detail**

Returns the counts of zombies removed and left.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Active clear or one of the last 32 session endings.

### `lf.places.describe`

Available since API 1.4.

**Arguments**

- `point:DescribePoint`

**Returns**

- `place:PlaceDescription|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `place_invalid`

**Detail**

Returns building and street words for a square. Street details are absent when unavailable.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. The last 128 squares are cached for the session.

### `lf.places.find`

Available since API 1.4.

**Arguments**

- `options:PlaceSearch`

**Returns**

- `place:FoundBuilding|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `place_invalid`
- `place_not_found`

**Detail**

Chooses a matching available building from map data. Distance is to the nearest wall. Room names are compared without case.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Building descriptions are cached for the session.

### `lf.places.prepare`

Available since API 1.4.

**Arguments**

- `request:PlacePreparation`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `place_invalid`
- `place_taken`
- `prepare_limit_reached`

**Detail**

Records an order for up to sixteen things including up to three bodies. Room placements accept large connected areas or a way to another room or outdoors through open ways, doors or stairs. A window alone does not qualify as an exit. The search tries other parts of the requested room name, then the nearest suitable room. If no square qualifies, the order fails with home_no_clear_square. Exact x, y and z coordinates skip the room access check. A repeated order with the same name and content is accepted. Allows 32 names per add-on and 128 per world, found ones included, and then returns prepare_limit_reached. An order reserves its building until found or failed.

**When it answers**

Starts now. Reports on a later update. Sets things out when the player is near, the site is loaded and the squares are out of sight. When only sight blocks placement, it rechecks the chosen squares and searches again if one becomes unusable.

**How long it lasts**

Saved with the world. Pending orders resume and each thing is attempted once.

### `lf.places.prepareStatus`

Available since API 1.4.

**Arguments**

- `name:Name`

**Returns**

- `status:PreparationStatus|nil`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `place_invalid`
- `place_not_found`
- `home_burned`
- `home_in_camp`
- `home_safehouse`
- `home_claimed`
- `home_protected`
- `home_no_clear_square`
- `note_not_found`

**Detail**

Reads the calling add-on's order. A failed order includes a reason. A found order stays found after reload.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Orders and their status are saved with the world.

### `lf.places.protect`

Available since API 1.4.

**Arguments**

- `point:ExactMapPoint`
- `options?:ProtectionOptions`

**Returns**

- `handle:string|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `place_invalid`
- `protect_limit_reached`
- `place_unloaded`
- `not_in_building`
- `player_nearby`
- `place_protected`
- `building_too_large`
- `room_has_no_door`
- `nothing_to_protect`
- `place_in_camp`
- `place_safehouse`
- `place_claimed`

**Detail**

Locks and strengthens eligible doors and windows of a loaded house. Allows four active protections per add-on and sixteen overall. Caps the house at 96 exterior openings and 128 objects. Ends on release, removal, a player within 12 metres, or after 168 game hours.

**When it answers**

Final when the call returns.

**How long it lasts**

Saved with the world. Active protection survives reload. Check protectStatus for its end.

### `lf.places.protectStatus`

Available since API 1.4.

**Arguments**

- `handle:string`

**Returns**

- `protection:ProtectionStatus|nil`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `protection_not_found`

**Detail**

Returns state, reason, scope, counts and bounds.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Active records and outstanding holds can survive reload. Recent endings are session state.

### `lf.places.release`

Available since API 1.4.

**Arguments**

- `handle:string`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `protection_not_found`

**Detail**

Opens room locks still held by the caller's protection.

**When it answers**

Final when the call returns. The protection ends before return. Unloaded openings are restored when their squares load.

**How long it lasts**

Saved with the world. Outstanding opening and room holds can survive reload.

### `lf.places.unwatch`

Available since API 1.4.

**Arguments**

- `handle:string`

**Returns**

- `accepted:boolean`
- `reason?:string`

**Reasons**

- `api_unavailable`
- `watch_not_found`

**Detail**

Removes a watch belonging to the caller.

**When it answers**

Final when the call returns.

**How long it lasts**

Session only. Removes the watch for the rest of the session.

### `lf.places.watch`

Available since API 1.4.

**Arguments**

- `area:WatchCircle|WatchBox`
- `onEnter?:function(PlaceEntered)`

**Returns**

- `handle:string|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `place_invalid`
- `watch_limit_reached`

**Detail**

Watches the local player enter from outside. Starting inside waits for the next entry. Each add-on can watch 64 places.

**When it answers**

Starts now. Reports on a later update. Enters on a check about once a second via the callback and place.entered.

**How long it lasts**

Session only. Until unwatched, disabled or reloaded.

### `lf.player.hurt`

Available since API 1.4.

**Arguments**

- `wounds:PlayerWound[]`

**Returns**

- `accepted:true|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `hurt_invalid`
- `player_unavailable`
- `player_too_hurt`

**Detail**

Applies one or two wounds to different parts. Refuses below 50 health or if the result would leave more than two parts bleeding. Scratches and lacerations carry no zombie infection.

**When it answers**

Final when the call returns.

**How long it lasts**

Saved with the world. The game saves the wounds normally.

### `lf.player.think`

Available since API 1.4.

**Arguments**

- `text:Text`

**Returns**

- `accepted:true|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `think_invalid`
- `think_cooldown`
- `player_unavailable`

**Detail**

Shows a thought over the living, awake local player. Wait five real seconds across add-ons and ten per add-on.

**When it answers**

Final when the call returns.

**How long it lasts**

Session only. The thought is transient.

### `lf.quests.finish`

Available since API 1.4.

**Arguments**

- `name:Name`
- `outcome?:QuestOutcome`

**Returns**

- `accepted:boolean|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `quest_invalid`
- `quest_not_found`
- `quest_finished`

**Detail**

Ends an open entry as done or failed. Leaving the outcome out means done.

**When it answers**

Final when the call returns.

**How long it lasts**

Saved with the world. Keeps the latest twenty ended entries per add-on.

### `lf.quests.get`

Available since API 1.4.

**Arguments**

- `name:Name`

**Returns**

- `entry:QuestSnapshot|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `quest_invalid`
- `quest_not_found`

**Detail**

Returns a detached copy of one owned Notebook entry.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. The entry is saved and can be read again.

### `lf.quests.list`

Available since API 1.4.

**Arguments**

None.

**Returns**

- `names:Name[]|nil`
- `reason?:string`

**Reasons**

- `api_unavailable`

**Detail**

Returns an array of the caller's entry names. Read each entry with get.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. Read again for the current list of saved entries.

### `lf.quests.remove`

Available since API 1.4.

**Arguments**

- `name:Name`

**Returns**

- `accepted:boolean|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `quest_invalid`
- `quest_not_found`

**Detail**

Deletes an owned open or ended entry.

**When it answers**

Final when the call returns.

**How long it lasts**

Saved with the world. The deletion is stored with the world.

### `lf.quests.set`

Available since API 1.4.

**Arguments**

- `name:Name`
- `entry:QuestEntry`

**Returns**

- `accepted:boolean|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_unavailable`
- `quest_invalid`
- `quest_finished`
- `quest_limit_reached`

**Detail**

Creates or updates the caller's open Notebook entry. Repeating the same entry has no effect. Allows ten open entries per add-on and 300 rows overall.

**When it answers**

Final when the call returns.

**How long it lasts**

Saved with the world. The open entry stays until changed or removed. Removal of its owner hides it.

### `lf.save.data`

Available since API 1.4.

**Arguments**

- `defaults:table`

**Returns**

- `data:table|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `save_section_taken`
- `save_data_invalid`

**Detail**

Restore copies defaults then overlays saved top-level keys. Limits are 2048 values, depth eight and 4096 UTF-16 code units per string. A rejected capture leaves the previous section intact.

**When it answers**

Final when the call returns. Returns the stable root at file load. Restore refills it before game.ready.

**How long it lasts**

Saved with the world. Bounded plain values persist in the world even if the owner is removed.

### `lf.save.section`

Available since API 1.0.

**Arguments**

- `section:SaveSection`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `save_section_invalid`
- `save_section_taken`

**Detail**

Uses the LF_AddonsV1 global ModData key.

**When it answers**

Final when the call returns. Registers callbacks at file load. Restore runs before game.ready and capture runs on save.

**How long it lasts**

Saved with the world. Section data survives removal. Register the callbacks again at file load.

### `lf.scenarios.current`

Available since API 1.4.

**Arguments**

None.

**Returns**

- `name:string|nil`
- `state:ScenarioState|api_unavailable`

**Reasons**

- `api_unavailable`

**Detail**

Reads the saved answer or waiting state. The owner gets its local name and others get the qualified ID. An unavailable handle returns nil and api_unavailable as its second result.

**When it answers**

Final when the call returns.

**How long it lasts**

Snapshot at the time of the call. The world's answer is saved.

### `lf.scenarios.define`

Available since API 1.4.

**Arguments**

- `definition:ScenarioDefinition`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `scenario_invalid`
- `scenario_name_taken`
- `scenario_limit_reached`
- `text_key_not_found`

**Detail**

Allows two story starts per add-on and eight overall. A new world with a choice waits for an answer, which is saved before the optional callback runs. Pending arrivals retry for one game day. Joined companions stay after the owner is removed.

**When it answers**

Queued until the world starts.

**How long it lasts**

Registered for the session. The world's choice and pending arrivals are saved.

### `lf.supplies.define`

Available since API 1.2.

**Present on handles declaring**

`1.0`

**Arguments**

- `definition:SupplyDefinition`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `supply_definition_invalid`
- `supply_name_taken`
- `supply_items_invalid`
- `supply_limit_reached`
- `text_key_not_found`

**Detail**

Adds a copied category for Search for supplies under Supplies to find. Up to 16 bind globally in add-on ID order. Use definitions.get to check it at game.ready.

**When it answers**

Queued until the world starts.

**How long it lasts**

Registered for the session.

### `lf.targets.define`

Available since API 1.3.

**Arguments**

- `definition:TargetRuleDefinition`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `target_rule_invalid`
- `target_rule_taken`
- `target_rule_limit_reached`

**Detail**

Allows up to two rules per add-on. Up to eight bind in add-on ID order. Native combat retains its close self-defence and active-grab priorities.

**When it answers**

Queued until the world starts.

**How long it lasts**

Registered for the session.

### `lf.tasks.every`

Available since API 1.0.

**Arguments**

- `definition:TaskDefinition`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `task_definition_invalid`
- `task_name_invalid`
- `task_interval_invalid`
- `task_lane_invalid`
- `task_callback_invalid`
- `task_name_taken`

**When it answers**

Queued until the world starts. Task callbacks run on later scheduler slices.

**How long it lasts**

Session only. Register the task again at file load.

### `lf.timedActions.define`

Available since API 1.3.

**Arguments**

- `definition:TimedActionDefinition`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `timed_action_invalid`
- `timed_action_taken`
- `timed_action_limit_reached`

**Detail**

The exact actor and work kit are available for the duration of the supervised start callback.

**When it answers**

Queued until the world starts.

**How long it lasts**

Registered for the session.

### `lf.voice.define`

Available since API 1.0.

**Arguments**

- `name:Name`
- `lines:VoiceSpecification`

**Returns**

- `topic:string|nil`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `voice_name_invalid`
- `voice_topic_taken`
- `voice_placeholder_invalid`
- `voice_line_taken`
- `voice_pool_invalid`
- `voice_key_invalid`
- `voice_lines_invalid`
- `voice_limit_reached`
- `text_key_not_found`

**Detail**

Returns the qualified topic. Use definitions.get with the local name to check it at game.ready.

**When it answers**

Queued until the world starts.

**How long it lasts**

Registered for the session.

### `lf.voice.extend`

Available since API 1.0.

**Arguments**

- `topic:string`
- `lines:VoiceSpecification`

**Returns**

- `accepted:boolean`
- `reason?:string`
- `fieldPath?:string`

**Reasons**

- `api_sealed`
- `voice_topic_not_public`
- `voice_key_not_public`
- `voice_placeholder_invalid`
- `voice_line_taken`
- `voice_pool_invalid`
- `voice_key_invalid`
- `voice_lines_invalid`
- `voice_limit_reached`
- `text_key_not_found`

**Detail**

Copies the lines. A seal conflict disables this add-on's voice. Use definitions.list to check the extension at game.ready.

**When it answers**

Queued until the world starts.

**How long it lasts**

Registered for the session.

### `lf.voice.say`

Available since API 1.0.

**Arguments**

- `companionId:string`
- `topic:string`
- `arguments?:VoiceArguments`

**Returns**

- `spoken:boolean`
- `reason?:string`

**Reasons**

- `voice_disabled`
- `api_unavailable`
- `voice_topic_not_public`
- `companion_not_found`
- `voice_topic_unavailable`
- `voice_arguments_invalid`
- `speech_cooldown`
- `speech_limit_reached`
- `speech_unavailable`

**Detail**

One successful line per add-on per 30 seconds, subject to the existing party speech budget.

**When it answers**

Final when the call returns.

**How long it lasts**

Session only. The displayed line and API cooldown are transient.

## Records

### `AddonDefinition`

Available since API 1.0.

**Fields**

- `api` — required API major.minor version string
- `id` — string, 3–48 bytes using lowercase letters, digits, dots or dashes
- `name` — Label, up to 96 UTF-8 bytes
- `version` — string, 1–32 UTF-16 code units

### `AddonHandle`

Available since API 1.0.

**Fields added in 1.4**

- `dialogue` — DialogueHandle
- `groups` — GroupHandle
- `inventory` — InventoryHandle
- `notes` — NoteHandle
- `npcs` — NpcHandle
- `places` — PlaceHandle
- `player` — PlayerHandle
- `quests` — QuestHandle
- `scenarios` — ScenarioHandle

**Fields**

- `behaviors` — API 1.3 BehaviorHandle
- `camp` — CampHandle
- `companions` — CompanionHandle
- `downtime` — DowntimeHandle
- `events` — EventHandle
- `folk` — FolkHandle
- `interactions` — API 1.3 InteractionHandle
- `isActive` — function
- `jobs` — JobHandle
- `orders` — API 1.3 OrderHandle
- `people` — API 1.3 PeopleHandle
- `save` — SaveHandle
- `supplies` — SupplyHandle
- `targets` — API 1.3 TargetHandle
- `tasks` — Tasks
- `timedActions` — API 1.3 TimedActionHandle
- `voice` — VoiceHandle

### `AddonSummary`

Available since API 1.0.

**Fields**

- `id` — string
- `name` — string
- `version` — string

### `BehaviorDefinition`

Available since API 1.3.

**Fields**

- `intervalMs` — whole milliseconds from 250 to 60000
- `name` — Name
- `propose` — function(id, context):BehaviorOffer or nil
- `tier` — idle or routine

**Detail**

Context holds the current order, position and known threat count. An explicit order also provides data and recentThreats, which indicates danger observed within five real-time seconds. Define up to four behaviors per add-on. Sixteen bind globally.

### `BehaviorHandle`

Available since API 1.3.

**Fields**

- `define` — function

### `BehaviorOffer`

Available since API 1.3.

**Fields**

- `action` — qualified timed action ID owned by this add-on
- `data` — optional bounded plain data

### `BodyPartName`

Available since API 1.4.

**Detail**

Use the exact game IDs Hand_L, Hand_R, ForeArm_L, ForeArm_R, UpperArm_L, UpperArm_R, Torso_Upper, Torso_Lower, Head, Neck, Groin, UpperLeg_L, UpperLeg_R, LowerLeg_L, LowerLeg_R, Foot_L or Foot_R.

### `BuiltinCompanionOrder`

Available since API 1.4.

**Values**

- `follow`
- `stay`
- `guard`
- `regroup`

### `CampArea`

Available since API 1.1.

**Fields**

- `x1` — number
- `x2` — number
- `y1` — number
- `y2` — number
- `z` — number

### `CampHandle`

Available since API 1.1.

**Fields**

- `get` — function

### `CampPoint`

Available since API 1.1.

**Fields**

- `x` — number
- `y` — number
- `z` — number

### `CampResident`

Available since API 1.1.

**Fields**

- `companion` — stable companion ID
- `onDuty` — boolean
- `role` — CampRole

### `CampRole`

Available since API 1.1.

**Values**

- `generalist`
- `guard`
- `builder`
- `quartermaster`
- `medic`
- `farmer`
- `angler`
- `trapper`
- `forager`
- `chef`
- `woodcutter`
- `corpsekeeper`
- `maintainer`

### `ClearArea`

Available since API 1.4.

**Fields**

- `radius` — metres from 1 to 30
- `x` — whole map coordinate from -1000000 to 1000000
- `y` — whole map coordinate from -1000000 to 1000000
- `z` — whole map level from -32 to 31

### `ClearFinished`

Available since API 1.4.

**Fields**

- `handle` — string, owner-scoped handle
- `left` — whole number left
- `outcome` — ClearOutcome other than pending
- `reason` — optional string
- `removed` — whole number removed

**Detail**

Reports a clear's ending and counts.

### `ClearOutcome`

Available since API 1.4.

**Values**

- `pending`
- `cleared`
- `failed`
- `interrupted`

### `ClothingEntry`

Available since API 1.2.

**Fields**

- `baseTexture` — optional zero-based base texture supported by the clothing item
- `texture` — optional zero-based texture selection supported by the clothing item
- `tint` — optional array of three finite RGB values from 0 to 1
- `type` — exact wearable item type

### `CompanionAdjustment`

Available since API 1.3.

**Fields added in 1.4**

- `bond` — optional whole bond delta from -10 to 10
- `trust` — optional whole trust delta from -10 to 10

**Fields**

- `health` — optional delta up to 50 points in either direction, clamped to 25–100
- `needs` — optional hunger, thirst, fatigue and stress deltas from -1 to 1, clamped to 0–1
- `skills` — optional exact perk IDs with whole deltas from -1 to 1, clamped to levels 0–10

### `CompanionHandle`

Available since API 1.0.

**Fields added in 1.4**

- `emote` — function
- `moveStatus` — function
- `moveTo` — function
- `order` — function
- `stopMove` — function

**Fields**

- `adjust` — API 1.3 function
- `get` — function
- `list` — function
- `sendAway` — API 1.3 function
- `zombify` — API 1.3 function

### `CompanionRoute`

Available since API 1.4.

**Fields**

- `loop` — optional boolean, default false, needs at least two points
- `points` — CompanionStop[], 1 to 16

### `CompanionStop`

Available since API 1.4.

**Fields**

- `dialogue` — optional Name of a bound conversation owned by the add-on
- `emote` — optional EmoteName
- `say` — optional Text, up to 189 UTF-8 bytes
- `wait` — optional real seconds from 0 to 600, default 0
- `x` — whole map coordinate from -1000000 to 1000000
- `y` — whole map coordinate from -1000000 to 1000000
- `z` — whole map level from -32 to 31

**Detail**

Set say or dialogue for stop talk. A conversation holds the route until it closes. Wait and emote start afterward.

### `DefinitionHandle`

Available since API 1.4.

**Fields**

- `get` — function
- `list` — function

### `DefinitionKind`

Available since API 1.4.

**Values**

- `behaviors`
- `dialogue`
- `downtime`
- `folk`
- `groups`
- `interactions`
- `jobs`
- `note`
- `npcs`
- `orders`
- `scenarios`
- `supplies`
- `targets`
- `timedActions`
- `voice`

### `DefinitionState`

Available since API 1.4.

**Values**

- `queued`
- `ready`
- `refused`
- `disabled`

**Detail**

queued means accepted before world start. ready means bound and working. refused means Living Fellows rejected the call or could not bind the definition. disabled means its kind or add-on is off.

### `DefinitionStatus`

Available since API 1.4.

**Fields**

- `fieldPath` — optional string
- `kind` — DefinitionKind
- `name` — optional string
- `reason` — optional string
- `state` — DefinitionState

**Detail**

An unusable local name is omitted. queued and ready have no reason except when a ready conversation's Talk topic was refused. In that case the row carries the topic reason and path.

### `DescribePoint`

Available since API 1.4.

**Fields**

- `x` — whole map coordinate from -1000000 to 1000000
- `y` — whole map coordinate from -1000000 to 1000000
- `z` — optional map level, default 0

### `DialogueChoice`

Available since API 1.4.

**Fields**

- `available` — optional function(id) returning true to show the choice
- `close` — optional true, exactly one of next or close is required
- `label` — Text, up to 189 UTF-8 bytes
- `next` — optional Name of a node
- `run` — optional function(id), return true to proceed, any other value refuses

### `DialogueCloseReason`

Available since API 1.4.

**Values**

- `finished`
- `player`
- `danger`
- `distance`
- `departed`
- `died`
- `disabled`
- `error`

### `DialogueDefinition`

Available since API 1.4.

**Fields**

- `name` — Name
- `nodes` — table mapping 1 to 32 Names to DialogueNode
- `start` — Name of the first node
- `topic` — optional DialogueTopic

### `DialogueHandle`

Available since API 1.4.

**Fields**

- `define` — function
- `open` — function

### `DialogueNode`

Available since API 1.4.

**Fields**

- `choices` — DialogueChoice[], 1 to 8
- `text` — Text or a dense list of 1 to 4 Text lines

### `DialogueTopic`

Available since API 1.4.

**Fields**

- `available` — optional function(id) returning true to show the topic
- `label` — Label
- `under` — DialogueTopicCategory

### `DialogueTopicCategory`

Available since API 1.4.

**Values**

- `check_in`
- `get_to_know`
- `support`

### `DowntimeDefinition`

Available since API 1.1.

**Fields added in 1.4**

- `priority` — optional DowntimePriority, default normal

**API 1.4 behavior**

The scores for low, normal and high are 14, 24 and 39. Needs such as rest still take priority.

**Fields**

- `candidate` — function(companionId, CampSnapshot): true or CampPoint or nil
- `cooldownMs` — nonnegative whole milliseconds after verified completion for the same companion and activity
- `durationMs` — whole milliseconds from 1 to 1,200,000 (20 minutes)
- `family` — DowntimeFamily
- `finish` — optional function(companionId, WorkOutcome), called on the deferred delivery slice
- `label` — Label
- `name` — Name
- `place` — DowntimePlace
- `pose` — WorkPose supported by the place

**Detail**

Return true to offer a seat or floor activity. Return a plain x, y, z point inside camp work reach for point activities. Living Fellows evaluates candidates only during eligible camp downtime; false, nil or an error offers no activity.

### `DowntimeFamily`

Available since API 1.1.

**Values**

- `chores`
- `habits`
- `media`
- `other`
- `reading_and_writing`
- `rest`
- `the_dead`
- `washing`

### `DowntimeHandle`

Available since API 1.1.

**Fields**

- `define` — function

### `DowntimePlace`

Available since API 1.1.

**Poses**

- `bed` — None
- `floor` — `work_hands`, `search`, `read`
- `point` — `work_hands`, `search`, `kneel`, `read`, `look_around`
- `seat` — `work_hands`, `search`, `read`

**Detail**

The keys name the available places. A bed takes real sleep to play its native lying animation in Build 42.23.0, so none of the light poses is offered for beds. Use a chair, the floor or a standing point instead.

### `DowntimePriority`

Available since API 1.4.

**Values**

- `low`
- `normal`
- `high`

### `EmoteName`

Available since API 1.4.

**Values**

- `wavehi`
- `wavebye`
- `clap`
- `thumbsup`
- `thankyou`
- `insult`
- `stop`
- `surrender`
- `thumbsdown`
- `followme`
- `comehere`
- `yes`
- `no`
- `shrug`
- `undecided`
- `ceasefire`
- `signalok`
- `moveout`
- `freeze`
- `followbehind`
- `signalfire`
- `comefront`
- `salute`

### `EscortFinished`

Available since API 1.4.

**Fields**

- `handle` — string, owner-scoped handle
- `id` — string, stable person ID
- `outcome` — EscortOutcome other than pending
- `reason` — optional string
- `talk` — optional StopTalk
- `talkReason` — optional string, present only when skipped

**Detail**

Reports the end after the person is released. A missing owner ends the escort quietly.

### `EscortOutcome`

Available since API 1.4.

**Values**

- `pending`
- `arrived`
- `died`
- `abandoned`
- `timed_out`
- `interrupted`

### `EscortTarget`

Available since API 1.4.

**Fields**

- `at` — DescribePoint
- `dialogue` — optional Name of a bound conversation owned by the add-on
- `hours` — optional game hours from 1 to 72
- `radius` — metres from 1 to 100
- `say` — optional Text, up to 189 UTF-8 bytes
- `stayGameHours` — optional game hours from 1 to 72, default 24

**Detail**

Use at most one of say or dialogue. The talk runs on arrival after release.

### `EventHandle`

Available since API 1.0.

**Fields**

- `off` — function
- `on` — function

### `ExactMapPoint`

Available since API 1.4.

**Fields**

- `x` — whole map coordinate from -1000000 to 1000000
- `y` — whole map coordinate from -1000000 to 1000000
- `z` — whole map level from -32 to 31

### `FolkChoiceResult`

Available since API 1.2.

**Fields**

- `ask` — optional list of up to eight exact item types taken from the player
- `give` — optional list of up to eight exact item types handed over by the Folk member
- `say` — optional beat ID from this template's lines
- `stage` — optional nonblank stage value, up to 64 bytes

**API 1.4 behavior**

The give list also accepts NoteReference entries for notes the Folk member carries.

**Detail**

Repeating an item type requires another physical item. Living Fellows verifies exact transfers before committing stage and speech. Failed transfers are rolled back or kept in custody for recovery.

### `FolkContext`

Available since API 1.2.

**Fields**

- `day` — integer world day
- `hour` — world hour from 0 up to 24
- `near` — boolean
- `standing` — FolkStanding

### `FolkDefinition`

Available since API 1.2.

**Fields added in 1.4**

- `clear` — optional radius in metres from 1 to 30, needs where.at
- `protect` — optional ProtectionScope, needs where.at
- `relationship` — optional StartingRelationship
- `route` — optional FolkRoute, required when moves is route
- `skills` — optional StartingSkills

**API 1.4 behavior**

A placed Folk waits for the player to approach its loaded home, then looks for a safe unseen square. It does not use a random Folk slot. It appears once per world and stays dead after death. The kit also accepts NoteReference entries.

**Fields**

- `appearance` — PersonAppearance; outfit required for Folk
- `canRecruit` — optional function(FolkStory):boolean, only true allows the normal recruitment checks
- `firstDay` — optional nonnegative whole world day, with the global first eligible day as a minimum
- `identity` — PersonIdentity
- `kit` — optional dense array of up to eight distinct exact item types, seeded once at spawn
- `lines` — optional FolkLines
- `menu` — optional ordered array of up to eight FolkMenuChoice rows with distinct names
- `moves` — FolkMovement that fits the placement
- `name` — Name
- `where` — FolkPlacement, exactly one selector

### `FolkHandle`

Available since API 1.2.

**Fields added in 1.4**

- `get` — function

**Fields**

- `define` — function

### `FolkLines`

Available since API 1.2.

**Detail**

Up to 16 local Name beat IDs with one to four Text lines each. Greet supplies the opening greeting when present. Menu choices can refer to any declared beat.

### `FolkMenuChoice`

Available since API 1.2.

**Fields added in 1.4**

- `dialogue` — optional Name of an owned conversation, used in place of run

**Fields**

- `available` — optional function(FolkStory, FolkContext):boolean, defaults to normal availability
- `label` — Label
- `name` — Name, unique within the Folk menu
- `run` — function(FolkStory, FolkContext):FolkChoiceResult or nil

**Detail**

A click revalidates the current actor interaction and passes fresh plain data to the guarded callbacks. A nil result declines the choice.

### `FolkMovement`

Available since API 1.2.

**Values added in 1.4**

- `route`

**Values**

- `post`
- `pace`
- `landmark`
- `roadside`

### `FolkPlacement`

Available since API 1.2.

**Fields added in 1.4**

- `at` — ExactMapPoint, exclusive with the other selectors
- `radius` — optional whole metres from 1 to 30, default 20, requires at

**Fields**

- `landmark` — one of four selectors, true
- `roadside` — one of four selectors, true
- `roomContains` — one of four selectors, dense array of 1–16 case-insensitive literal room fragments
- `rooms` — one of four selectors, dense array of 1–16 case-insensitive exact room names

**Detail**

Each room name or fragment is at most 160 bytes. Post and Pace use a room selector. Roadside and Landmark each require the matching outside selector.

### `FolkRoute`

Available since API 1.4.

**Fields**

- `hours` — optional FolkRouteHours
- `points` — FolkRoutePoint[], 2 to 16, inside the home radius

### `FolkRouteHours`

Available since API 1.4.

**Fields**

- `from` — whole hour 0 to 23
- `to` — whole hour 0 to 23, distinct from from

**Detail**

The window can wrap midnight. Outside it the person holds the home.

### `FolkRoutePoint`

Available since API 1.4.

**Fields**

- `emote` — optional EmoteName
- `say` — optional Text, up to 189 UTF-8 bytes
- `wait` — optional real seconds from 0 to 600, default 0
- `x` — whole map coordinate from -1000000 to 1000000
- `y` — whole map coordinate from -1000000 to 1000000
- `z` — whole map level from -32 to 31

### `FolkStanding`

Available since API 1.2.

**Values**

- `wary`
- `tolerated`
- `trusted`
- `hostile`

### `FolkState`

Available since API 1.4.

**Values**

- `waiting`
- `active`
- `recruited`
- `dead`
- `left`
- `retired`

### `FolkStatus`

Available since API 1.4.

**Fields**

- `companion` — optional string, recruited companion ID
- `folk` — string, qualified Folk ID
- `met` — boolean
- `person` — optional string, active person ID
- `stage` — string, initially unmet
- `state` — FolkState

### `FolkStory`

Available since API 1.2.

**Fields**

- `stage` — current stage, starts at unmet

**Detail**

A fresh plain-data copy within depth four and 64 entries. Only a returned choice stage commits a public story change.

### `FoundBuilding`

Available since API 1.4.

**Fields**

- `id` — string, building ID
- `kind` — PlaceKind
- `rooms` — list of game room names
- `text` — string
- `x` — whole map x coordinate
- `y` — whole map y coordinate
- `z` — whole map level

### `GroupDefinition`

Available since API 1.4.

**Fields**

- `clear` — optional radius in metres from 1 to 30, requires where or manual spawning
- `firstDay` — optional whole day from 0 to 1000000, default 0
- `kind` — GroupKind
- `label` — optional Label
- `lastDay` — optional whole day from firstDay to 1000000
- `members` — GroupMember[], 1 to 4
- `name` — Name
- `protect` — optional ProtectionScope, requires where or manual spawning
- `spawn` — optional manual, exclusive with where
- `where` — optional GroupPlacement

### `GroupHandle`

Available since API 1.4.

**Fields**

- `define` — function
- `get` — function

### `GroupIdentity`

Available since API 1.4.

**Fields**

- `background` — optional Living Fellows background ID
- `forename` — optional Label, supply both names or neither
- `gender` — female or male
- `personality` — optional Personality
- `surname` — optional Label, supply both names or neither

### `GroupKind`

Available since API 1.4.

**Values**

- `household`
- `bandits`

### `GroupMember`

Available since API 1.4.

**Fields**

- `appearance` — optional PersonAppearance
- `identity` — GroupIdentity
- `kit` — optional list of exact item types or NoteReference entries, up to 20
- `relationship` — optional StartingRelationship
- `skills` — optional StartingSkills
- `weapon` — optional PersonSpawnWeapon

### `GroupMemberState`

Available since API 1.4.

**Values**

- `waiting`
- `active`
- `recruited`
- `dead`
- `left`
- `prisoner`

### `GroupMemberStatus`

Available since API 1.4.

**Fields**

- `companion` — optional string, companion ID
- `person` — optional string, person ID
- `state` — GroupMemberState

### `GroupPlacement`

Available since API 1.4.

**Fields**

- `at` — ExactMapPoint
- `radius` — optional whole home and chase radius from 1 to 30 metres, default 20 for households or 24 for bandits

### `GroupState`

Available since API 1.4.

**Values**

- `waiting`
- `retired`
- `active`
- `destroyed`
- `dispersed`

### `GroupStatus`

Available since API 1.4.

**Fields**

- `discovered` — boolean
- `group` — string, qualified group ID
- `home` — optional ExactMapPoint
- `kind` — GroupKind
- `members` — GroupMemberStatus[] in definition order
- `standing` — FolkStanding
- `state` — GroupState

### `InteractionDefinition`

Available since API 1.3.

**Fields**

- `available` — function(id):boolean
- `label` — Label
- `name` — Name
- `run` — function(id)

**Detail**

Available must return true. A valid click executes once and its result is informational.

### `InteractionHandle`

Available since API 1.3.

**Fields**

- `define` — function

### `InventoryExchange`

Available since API 1.4.

**Fields**

- `receipt` — Name, stable for this transaction
- `toPerson` — optional exact item types, up to 8, default empty
- `toPlayer` — optional list of exact item types or NoteReference entries, up to 8, default empty

**Detail**

At least one item must move. Repeat a type to transfer multiple items. A save can hold receipts for 16 add-ons. Each can keep 64 committed or pending and 16 rolled-back receipts.

### `InventoryHandle`

Available since API 1.4.

**Fields**

- `exchange` — function
- `list` — function
- `status` — function

### `ItemCount`

Available since API 1.4.

**Fields**

- `count` — positive whole number
- `type` — string, exact item type

### `JobDefinition`

Available since API 1.1.

**Fields**

- `affinity` — CampRole to number, 0–25 with at least one positive weight
- `finish` — optional function(JobRun, WorkOutcome), called on the deferred delivery slice
- `intervalMs` — integer, at least 30000
- `label` — Label
- `limit` — integer, 1–3 open jobs of this kind, 8 total per add-on
- `name` — Name
- `outdoor` — optional boolean, marks the entire job as outdoor work
- `plan` — function(CampSnapshot): JobPlan or nil
- `retryMs` — integer, at least 30000

### `JobHandle`

Available since API 1.1.

**Fields**

- `define` — function

### `JobKind`

Available since API 1.1.

**Values**

- `barricade`
- `build`
- `camp_craft`
- `clean`
- `cook`
- `craft_supply`
- `farm`
- `fetch`
- `forage`
- `gather_materials`
- `generator_service`
- `haul`
- `inflate_tires`
- `maintain`
- `preserve`
- `production`
- `radio_work`
- `refuel_generator`
- `refuel_vehicle`
- `repair`
- `replace_bandage`
- `sort`
- `sort_floor`
- `stack_logs`
- `trap`
- `trap_supply`
- `unload_vehicle`
- `wash_dressings`
- `wash_vehicle`

### `JobPlan`

Available since API 1.1.

**Reasons added in 1.4**

- `emote_invalid`

**API 1.4 behavior**

The same target and steps fields apply to 1.4 plans. Steps may include emote. The first move step supplies the work position. Without a move step, the plan uses the camp centre as its target position.

**Fields**

- `steps` — WorkStep[]
- `target` — plain data table with up to 64 values, including the root

**Detail**

The target can contain tables up to two levels below its root. String keys and values are limited to 189 UTF-16 code units. Rejected plans are discarded during admission. Reasons include job_plan_invalid, job_plan_target_invalid, work_steps_invalid, work_steps_limit_reached, pose_not_found, work_target_unavailable, job_limit_reached, and camp_unavailable.

**Reasons**

- `job_plan_invalid`
- `job_plan_target_invalid`
- `work_steps_invalid`
- `work_steps_limit_reached`
- `pose_not_found`
- `work_target_unavailable`
- `job_limit_reached`
- `camp_unavailable`

### `JobRun`

Available since API 1.1.

**Fields**

- `companion` — string
- `id` — string
- `kind` — string
- `target` — plain data table

### `Label`

Available since API 1.1.

**Detail**

Display Text with a limit of 48 UTF-8 bytes unless the field specifies a different cap.

### `MoveFinished`

Available since API 1.4.

**Fields**

- `handle` — string, owner-scoped handle
- `id` — string, stable person ID
- `outcome` — MoveOutcome other than pending
- `reason` — optional string

**Detail**

Reports a move's terminal state after it can be read.

### `MoveOutcome`

Available since API 1.4.

**Values**

- `pending`
- `arrived`
- `interrupted`
- `failed`

### `Name`

Available since API 1.0.

**Detail**

A local ID of 1–47 ASCII bytes. Start with a lowercase letter or digit, followed by lowercase letters, digits, underscores or hyphens.

### `NoteDefinition`

Available since API 1.4.

**Fields**

- `item` — optional exact type of a nonwritable literature item, default Base.Note
- `look` — optional handwritten or typed, default handwritten
- `name` — Name
- `text` — Text with optional line breaks, up to 3000 UTF-8 bytes
- `title` — Text, up to 80 UTF-8 bytes

### `NoteHandle`

Available since API 1.4.

**Fields**

- `create` — function
- `define` — function
- `readAt` — function

### `NoteReference`

Available since API 1.4.

**Fields**

- `note` — Name of a note defined by the calling add-on

### `NpcDefinition`

Available since API 1.4.

**Fields**

- `hostileKey` — optional nonblank printable string, hostile only when its value is true
- `modDataKey` — nonblank printable string whose presence marks the kind
- `name` — Name

### `NpcHandle`

Available since API 1.4.

**Fields**

- `define` — function
- `status` — function

### `NpcStatus`

Available since API 1.4.

**Fields**

- `hostile` — whole number of observed hostile bodies
- `neutral` — whole number of observed neutral bodies

### `OrderDefinition`

Available since API 1.3.

**Fields**

- `apply` — function(id, payload, context):OrderIntent or nil
- `available` — function(id, context):boolean
- `groupable` — optional boolean
- `label` — Label
- `menu` — person or ground
- `name` — Name
- `payload` — optional function(id, context):plain data

**Detail**

Context holds the menu location and at for a ground target. Define up to four orders per add-on. Sixteen bind globally.

### `OrderHandle`

Available since API 1.3.

**Fields**

- `define` — function

### `OrderIntent`

Available since API 1.3.

**Fields**

- `behavior` — qualified behavior ID owned by this add-on
- `data` — optional bounded plain data

### `PeopleHandle`

Available since API 1.3.

**Fields added in 1.4**

- `escort` — function
- `escortStatus` — function
- `leave` — function
- `standoff` — function
- `standoffStatus` — function
- `stopEscort` — function
- `stopStandoff` — function

**Fields**

- `find` — function
- `get` — function
- `setCanRecruit` — function
- `spawn` — function
- `spawnStatus` — function

### `PersonAppearance`

Available since API 1.2.

**Fields**

- `beard` — spawn only, optional native beard model name up to 96 UTF-8 bytes
- `bodyVisuals` — spawn only, optional dense list of up to eight exact item types with a body visual
- `clothes` — optional dense array of up to eight exact clothing item types or ClothingEntry records
- `hair` — spawn only, optional native hair model name up to 96 UTF-8 bytes
- `hairColor` — spawn only, optional array of three finite RGB values from 0 to 1
- `outfit` — exact native outfit ID, up to 160 bytes
- `skin` — spawn only, optional native skin index from 0 to 31

**Detail**

The outfit and clothes field limits above are for Folk. A spawn takes an outfit ID up to 96 UTF-8 bytes and up to 24 distinct wearable items.

### `PersonFate`

Available since API 1.3.

**Values**

- `left`
- `died`

### `PersonIdentity`

Available since API 1.2.

**API 1.4 behavior**

A Folk definition may also supply background. Its value must name a Living Fellows background.

**Fields**

- `background` — optional Living Fellows background ID for spawn
- `forename` — Label
- `gender` — female or male
- `personality` — optional Personality, defaults to practical for Folk
- `surname` — Label

**Detail**

Folk require both names. A spawn can omit either name to use the native name generator.

### `PersonRecruitContext`

Available since API 1.3.

**Fields**

- `person` — exact person ID
- `stage` — only for add-on Folk, current story stage

### `PersonSnapshot`

Available since API 1.3.

**API 1.4 behavior**

A recruited person can include the relationship block. A neutral person has no relationship block.

**Fields**

- `recruited` — boolean

**Detail**

The CompanionSnapshot fields with recruited added. Neutral people have no order, activity or camp role.

### `PersonSpawnPoint`

Available since API 1.3.

**Fields**

- `x` — finite map coordinate
- `y` — finite map coordinate
- `z` — finite whole map level

### `PersonSpawnRequest`

Available since API 1.3.

**Fields added in 1.4**

- `clear` — optional radius in metres from 1 to 30, best-effort clear before arrival
- `relationship` — optional StartingRelationship

**Fields**

- `appearance` — optional PersonAppearance
- `at` — PersonSpawnPoint
- `canRecruit` — stranger only, optional function(PersonRecruitContext):boolean
- `greeting` — stranger only, optional own dialogue topic
- `health` — optional starting health from 25 to 100
- `how` — appear or walk_in
- `identity` — PersonIdentity
- `key` — optional local Name scoped to the calling add-on
- `kit` — optional dense list of up to 20 exact item types or NoteReference entries
- `needs` — optional hunger, thirst, fatigue and stress values from 0 to 1
- `recruited` — boolean
- `refusal` — stranger only, optional own dialogue topic
- `skills` — optional exact native perk IDs mapped to whole starting levels from 0 to 5, up to 64
- `stayGameHours` — stranger only, optional stay from 1 to 72 game hours, defaults to 24
- `weapon` — optional PersonSpawnWeapon

**Detail**

Appear uses a loaded safe square within 30 m. Walk_in finds an unseen safe approach to the requested location. A guarded stranger is recruitable through ordinary Talk when its callback returns true.

### `PersonSpawnWeapon`

Available since API 1.3.

**Fields**

- `ammo` — optional whole loose reserve rounds from 0 to 60 for a ranged weapon
- `loaded` — optional boolean for a ranged weapon
- `type` — exact weapon item type

**Detail**

A loaded ranged weapon receives a full native magazine or tube and a chambered round if supported.

### `Personality`

Available since API 1.2.

**Values**

- `brave`
- `caring`
- `cautious`
- `practical`

### `PlaceDescription`

Available since API 1.4.

**Fields**

- `direction` — optional compass direction in words
- `kind` — PlaceKind
- `meters` — optional number
- `street` — optional string
- `text` — optional string, display phrase

### `PlaceEntered`

Available since API 1.4.

**Fields**

- `handle` — string, owner-scoped handle
- `x` — whole map x coordinate
- `y` — whole map y coordinate
- `z` — whole map level

**Detail**

Reports entry to a watched area.

### `PlaceHandle`

Available since API 1.4.

**Fields**

- `clear` — function
- `clearStatus` — function
- `describe` — function
- `protect` — function
- `protectStatus` — function
- `release` — function
- `unwatch` — function
- `watch` — function

### `PlaceKind`

Available since API 1.4.

**Values**

- `house`
- `store`
- `gas_station`
- `police`
- `fire_station`
- `building`
- `outdoors`

### `PlacePreparation`

Available since API 1.4.

**Fields**

- `name` — Name
- `place` — optional building ID, required when using a room
- `things` — list of 1 to 16 PreparedThing entries

### `PlaceSearch`

Available since API 1.4.

**Fields**

- `allowVisited` — optional boolean, default false
- `kind` — optional PlaceKind, excluding outdoors
- `maxDistance` — optional metres, default and maximum 500
- `minDistance` — optional metres, default 0
- `near` — optional table with x and y, defaults to the player
- `rooms` — optional list of game room names

### `PlayerHandle`

Available since API 1.4.

**Fields**

- `hurt` — function
- `think` — function

### `PlayerWound`

Available since API 1.4.

**Fields**

- `part` — BodyPartName
- `wound` — PlayerWoundKind

**Detail**

Lacerations are refused on the neck. Pain raises stiffness to at least 40.

### `PlayerWoundKind`

Available since API 1.4.

**Values**

- `scratch`
- `laceration`
- `pain`

### `PreparationStatus`

Available since API 1.4.

**Values**

- `pending`
- `placed`
- `found`
- `failed`

### `PreparedBody`

Available since API 1.4.

**Fields**

- `gender` — male or female
- `items` — optional list of up to eight exact item types
- `outfit` — optional outfit name

**Detail**

The game chooses which way the body lies.

### `PreparedThing`

Available since API 1.4.

**Fields**

- `at` — ExactMapPoint
- `blood` — whole count from 1 to 30
- `body` — PreparedBody
- `inside` — optional boolean for note or item
- `item` — exact item type
- `note` — Name of a defined note
- `room` — game room name

**Detail**

Give one of note, item, body or blood, and one of room or at.

### `ProtectionBounds`

Available since API 1.4.

**Fields**

- `x1` — whole first x coordinate
- `x2` — whole last x coordinate
- `y1` — whole first y coordinate
- `y2` — whole last y coordinate
- `z` — map level

### `ProtectionOptions`

Available since API 1.4.

**Fields**

- `scope` — optional ProtectionScope, default building

**Detail**

Room scope includes up to eight interior room doors.

### `ProtectionScope`

Available since API 1.4.

**Values**

- `building`
- `room`

### `ProtectionState`

Available since API 1.4.

**Values**

- `protected`
- `ended`

### `ProtectionStatus`

Available since API 1.4.

**Fields**

- `bounds` — ProtectionBounds
- `doors` — number
- `handle` — string, owner-scoped handle
- `reason` — optional string
- `scope` — ProtectionScope
- `state` — ProtectionState
- `windows` — number

### `QuestEntry`

Available since API 1.4.

**Fields**

- `at` — optional ExactMapPoint
- `canDrop` — optional boolean, default false
- `giver` — optional Text, up to 96 UTF-8 bytes
- `place` — optional Text, up to 96 UTF-8 bytes
- `quiet` — optional boolean, default false
- `steps` — optional QuestStep[], up to 8
- `text` — optional Text, up to 400 UTF-8 bytes
- `title` — Text, up to 64 UTF-8 bytes

### `QuestHandle`

Available since API 1.4.

**Fields**

- `finish` — function
- `get` — function
- `list` — function
- `remove` — function
- `set` — function

### `QuestOutcome`

Available since API 1.4.

**Values**

- `done`
- `failed`

### `QuestSnapshot`

Available since API 1.4.

**Fields**

- `at` — optional ExactMapPoint
- `canDrop` — optional boolean, default false
- `giver` — optional Text, up to 96 UTF-8 bytes
- `name` — Name
- `place` — optional Text, up to 96 UTF-8 bytes
- `quiet` — optional boolean, default false
- `state` — QuestState
- `steps` — optional QuestStep[], up to 8
- `text` — optional Text, up to 400 UTF-8 bytes
- `title` — Text, up to 64 UTF-8 bytes

### `QuestState`

Available since API 1.4.

**Values**

- `open`
- `done`
- `failed`
- `dropped`

### `QuestStep`

Available since API 1.4.

**Fields**

- `done` — optional boolean, default false
- `text` — Text, up to 120 UTF-8 bytes

### `ReceiptState`

Available since API 1.4.

**Values**

- `unknown`
- `committed`
- `pending`
- `rolled_back`

### `RelationshipSnapshot`

Available since API 1.4.

**Fields**

- `bond` — number, 0 to 100
- `score` — number
- `tier` — RelationshipTier
- `trust` — number, 0 to 100

### `RelationshipTier`

Available since API 1.4.

**Values**

- `cautious`
- `ally`
- `trusted`
- `close`
- `family`

### `SaveHandle`

Available since API 1.0.

**Fields added in 1.4**

- `data` — function

**Fields**

- `section` — function

### `SaveSection`

Available since API 1.0.

**Fields**

- `capture` — function returning plain data
- `depth` — integer from 0 to 8
- `entries` — integer from 1 to 8192
- `restore` — function receiving a fresh data copy or nil for a new section

**Detail**

The root counts toward the entry cap and starts at depth zero. Strings and string keys are capped at 4096 UTF-16 code units. All sections share a 32768-entry cap. Restore may refuse by returning false.

### `ScenarioArrival`

Available since API 1.4.

**Fields**

- `id` — optional string, present on spawn
- `key` — Name
- `outcome` — spawned or failed
- `reason` — optional string, present on failure

### `ScenarioContext`

Available since API 1.4.

**Fields**

- `name` — Name

### `ScenarioDefinition`

Available since API 1.4.

**Fields**

- `description` — Text, up to 400 UTF-8 bytes
- `label` — Label
- `name` — Name
- `people` — optional ScenarioPerson[], 0 to 4, default empty
- `run` — optional function(ScenarioContext), called once after the choice is saved

### `ScenarioHandle`

Available since API 1.4.

**Fields**

- `current` — function
- `define` — function

### `ScenarioPerson`

Available since API 1.4.

**Fields**

- `appearance` — optional PersonAppearance
- `health` — optional starting health from 25 to 100
- `how` — optional appear or walk_in, default appear
- `identity` — GroupIdentity
- `key` — Name, unique within the story
- `kit` — optional list of exact item types or NoteReference entries, up to 20
- `needs` — optional hunger, thirst, fatigue and stress values from 0 to 1
- `relationship` — optional StartingRelationship
- `skills` — optional StartingSkills
- `weapon` — optional PersonSpawnWeapon

### `ScenarioState`

Available since API 1.4.

**Values**

- `chosen`
- `waiting`
- `none`
- `not_offered`

### `Scene`

Available since API 1.4.

**Fields**

- `beats` — ordered SceneBeat[] with 1 to 32 beats
- `from` — optional whole number, the first beat to play. 1 when left out. One past the last beat finishes the scene without a line
- `people` — table mapping 1 to 4 local Names to distinct person IDs

**Detail**

The scene is copied and validated before it starts. Beats keep their number in the list, also when the scene starts later in it.

### `SceneBeat`

Available since API 1.4.

**Fields**

- `emote` — optional EmoteName
- `say` — optional Text up to 189 bytes
- `think` — optional Text up to 189 bytes
- `wait` — optional number from 0.5 to 60 seconds
- `who` — optional Name from people

**Detail**

Use who with say or emote. A thought can have a wait, and a wait can stand alone. A busy actor may skip an emote.

### `SceneFinished`

Available since API 1.4.

**Fields**

- `beat` — whole number from 0 to 32, last beat played
- `handle` — string, owner-scoped handle
- `outcome` — SceneOutcome other than pending
- `reason` — optional interruption reason

**Detail**

An interruption reports danger_nearby, person_unavailable, person_busy, order_changed, person_too_far, player_too_far, player_unavailable or scene_stopped.

### `SceneOutcome`

Available since API 1.4.

**Values**

- `pending`
- `finished`
- `interrupted`

### `SpawnStatus`

Available since API 1.3.

**Values**

- `pending`
- `spawned`
- `failed`

### `StandoffDemand`

Available since API 1.4.

**Fields**

- `after` — optional leave or stay, default leave
- `seconds` — optional real seconds from 10 to 60, default 20
- `take` — toll or ItemCount[], at most seven items in all

### `StandoffFinished`

Available since API 1.4.

**Fields**

- `handle` — string, owner-scoped handle
- `items` — ItemCount[] of paid goods
- `outcome` — StandoffOutcome other than pending
- `people` — string[] of robber IDs
- `reason` — optional string

**Detail**

Reports the scene's outcome when decided.

### `StandoffOutcome`

Available since API 1.4.

**Values**

- `pending`
- `paid`
- `refused`
- `fought`
- `fled`
- `interrupted`

### `StartingRelationship`

Available since API 1.4.

**Fields**

- `bond` — optional whole number from 0 to 50
- `trust` — optional whole number from 0 to 50

**Detail**

Supply at least one. These are starting values.

### `StartingSkills`

Available since API 1.4.

**Detail**

Map up to 64 exact native perk IDs to whole levels from 0 to 5.

### `StopTalk`

Available since API 1.4.

**Values**

- `said`
- `opened`
- `skipped`

### `SupplyDefinition`

Available since API 1.2.

**Fields**

- `items` — dense array of 1–64 exact script item types or tag references, 160 UTF-16 code units per entry
- `label` — Label
- `maxQuantity` — optional integer from 1 to 16, defaults to 8
- `name` — Name
- `roomContains` — optional list of up to 16 literal case-insensitive room fragments, 160 UTF-16 code units per entry
- `storage` — optional stock storage category ID, defaults to general

**Detail**

Exact script item types are case-sensitive. Use tag:Name for a base tag, or tag:namespace:name for a qualified tag. Tag matching is case-insensitive. The author kit checks item types against the installed game.

### `SupplyHandle`

Available since API 1.2.

**Fields**

- `define` — function

### `TargetHandle`

Available since API 1.3.

**Fields**

- `define` — function

### `TargetRuleDefinition`

Available since API 1.3.

**Fields**

- `modDataKey` — nonblank plain string
- `name` — Name
- `rule` — ignore or priority

**Detail**

A zombie matches when the exact mod-data key has boolean value true.

### `TaskDefinition`

Available since API 1.0.

**Fields**

- `intervalMs` — finite number of milliseconds, at least 250; rounded down
- `lane` — normal or background
- `name` — Name
- `run` — function(remainingMs:number) -> pending or nil

### `Tasks`

Available since API 1.0.

**Fields**

- `every` — function

### `Text`

Available since API 1.0.

**Detail**

Nonblank, printable single-line text in any language or a TranslationKey. Limits count UTF-8 bytes. Lines and clean twins allow 189 bytes.

### `TimedActionDefinition`

Available since API 1.3.

**Fields**

- `name` — Name
- `start` — function(actor, kit:TimedActionKit, data)

**Detail**

The start callback can queue one exact supervised action on that actor. Define up to four timed actions per add-on. Sixteen bind globally.

### `TimedActionHandle`

Available since API 1.3.

**Fields**

- `define` — function

### `TimedActionKit`

Available since API 1.3.

**Fields**

- `invoke` — function(object, method, ...):called, result
- `limitWorkWaterFill` — function(action, maximum):accepted, reason
- `prepareWorkInventory` — function(items, primary?, secondary?):accepted, reason
- `queueTrackedWork` — function(action):accepted, reason
- `restoreWorkInventory` — function():accepted, reason

**Detail**

Use dot calls during start. The kit belongs to the exact actor and expires when start returns. Queue one stock timed action. Living Fellows observes completion or cancellation before restoring staged inventory.

### `TranslationKey`

Available since API 1.2.

**Fields**

- `translate` — a stock game translation key, up to 160 UTF-8 bytes

**Detail**

Provide English text in the game translation files. Living Fellows resolves the current language when it shows a label, name or line. Missing or malformed localized values use English. Voice lines retain their numbered placeholders and use the same values in every language.

### `VoiceArguments`

Available since API 1.0.

**Detail**

A dense array of strings, finite numbers or booleans supplied to the numbered placeholders.

**Maxvalues**

`16`

**Stringbytes**

`189`

### `VoiceHandle`

Available since API 1.0.

**Fields**

- `define` — function
- `extend` — function
- `say` — function

### `VoiceSpecification`

Available since API 1.0.

**Detail**

Voice keys map to nonempty arrays of Text or {Text, clean = Text} pairs. The personalityMoods.brave.steady key selects a personality and mood together. An extension uses the keys and placeholders declared by its public topic.

**Linebytes**

`189`

**Maxplaceholders**

`16`

**Maxqueuedentries**

`8192`

**Definitionname**

`Name`

### `WatchBox`

Available since API 1.4.

**Fields**

- `x1` — whole first x coordinate
- `x2` — whole last x coordinate, at most 200 more than x1
- `y1` — whole first y coordinate
- `y2` — whole last y coordinate, at most 200 more than y1
- `z` — optional map level, omit for all floors

### `WatchCircle`

Available since API 1.4.

**Fields**

- `radius` — metres from 1 to 100, measured from the square centre
- `x` — whole map coordinate from -1000000 to 1000000
- `y` — whole map coordinate from -1000000 to 1000000
- `z` — optional map level, omit for all floors

### `WorkOutcome`

Available since API 1.1.

**Values**

- `completed`
- `cancelled`
- `failed`

### `WorkPose`

Available since API 1.1.

**Values**

- `work_hands`
- `search`
- `kneel`
- `read`
- `look_around`

### `WorkStep`

Available since API 1.1.

**Values added in 1.4**

- `emote`

**API 1.4 behavior**

Add { "emote", EmoteName } to play a stock emote once during the job.

**Values**

- `move_to`
- `pose`
- `wait`
- `say`

**Detail**

At most 16 steps. Use { "move_to", x = x, y = y, z = z }, { "pose", WorkPose, milliseconds }, { "wait", milliseconds }, or { "say", topic }. Move targets must be within camp work reach and have a 60000 ms timeout. Pose and wait durations are from 1 to 30000 ms. A refused voice line does not fail the run.

## Topics

### `ambient.dusk`

Available since API 1.0.

**Owner**

`Dialogue`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `low`
- `practical`

**Trigger**

The group notices evening approaching away from camp.

### `ambient.dusk.camp`

Available since API 1.0.

**Owner**

`Dialogue`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `low`
- `practical`

**Trigger**

The group notices evening approaching at camp.

### `ambient.fog`

Available since API 1.0.

**Owner**

`Dialogue`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `low`
- `practical`

**Trigger**

A companion comments on fog.

### `ambient.morning`

Available since API 1.0.

**Owner**

`Dialogue`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `low`
- `practical`

**Trigger**

The group notices morning arriving.

### `ambient.rain`

Available since API 1.0.

**Owner**

`Dialogue`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `low`
- `practical`

**Trigger**

A companion comments on rain.

### `banter.crowd.yield`

Available since API 1.0.

**Owner**

`Banter`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `practical`
- `stressed`

**Placeholders**

- `%1` — the other survivor's name

**Trigger**

A companion asks someone in their path to make room.

### `banter.follow`

Available since API 1.0.

**Owner**

`Banter`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `hopeful`
- `low`
- `practical`
- `steady`
- `stressed`

**Trigger**

Companions make incidental conversation while following.

### `banter.routine`

Available since API 1.0.

**Owner**

`Banter`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `hopeful`
- `low`
- `practical`
- `steady`
- `stressed`

**Trigger**

Companions make incidental conversation during quiet moments.

### `burial.dig.done`

Available since API 1.0.

**Owner**

`Production`

**Voices**

- `brave`
- `caring`
- `common`
- `low`
- `practical`

**Trigger**

A companion finishes digging a grave.

### `burial.dig.start`

Available since API 1.0.

**Owner**

`Production`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `low`
- `practical`
- `stressed`

**Trigger**

A companion starts digging a grave.

### `burial.fallen`

Available since API 1.0.

**Owner**

`Production`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `low`
- `practical`

**Placeholders**

- `%1` — the deceased person's name

**Trigger**

A companion acknowledges a named person who died.

### `combat.kill`

Available since API 1.0.

**Owner**

`Dialogue`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `practical`
- `personalityMoods.brave.steady`
- `stressed`

**Trigger**

A companion comments after a credited zombie kill.

### `gestures.sneeze`

Available since API 1.0.

**Owner**

`Gestures`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `practical`

**Trigger**

A companion sneezes outside stealth-specific contexts.

### `gestures.stretch`

Available since API 1.0.

**Owner**

`Gestures`

**Voices**

- `common`

**Trigger**

A resting companion stretches in an eligible quiet moment.

### `guidance.first_meeting`

Available since API 1.0.

**Owner**

`Dialogue`

**Voices**

- `common`

**Trigger**

The early survivor calls out to the player.

### `guidance.recruit_hint`

Available since API 1.0.

**Owner**

`Dialogue`

**Voices**

- `common`

**Trigger**

A newly recruited companion explains how they will follow.

### `power_night.comment`

Available since API 1.0.

**Owner**

`PowerNight`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `practical`

**Placeholders**

- `%1` — the programme title

**Trigger**

A companion reacts to a programme during a camp Power Night.

### `radio_work.found_female`

Available since API 1.0.

**Owner**

`Dialogue`

**Voices**

- `common`

**Trigger**

A camp radio search finds a woman.

### `radio_work.found_male`

Available since API 1.0.

**Owner**

`Dialogue`

**Voices**

- `common`

**Trigger**

A camp radio search finds a man.

### `radio_work.quiet`

Available since API 1.0.

**Owner**

`Dialogue`

**Voices**

- `common`

**Trigger**

A camp radio search ends after hearing no survivor.

### `radio_work.start`

Available since API 1.0.

**Owner**

`Dialogue`

**Voices**

- `common`

**Trigger**

A companion starts a camp radio search.

### `respects.act`

Available since API 1.0.

**Owner**

`DowntimeRespect`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `practical`

**Trigger**

A companion stops to pay respects at a body.

### `respects.memento`

Available since API 1.0.

**Owner**

`DowntimeRespect`

**Voices**

- `caring`
- `common`

**Placeholders**

- `%1` — the memento's label

**Trigger**

A companion comments on a memento left with the body.

### `study.open`

Available since API 1.0.

**Owner**

`DowntimeStudy`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `hopeful`
- `low`
- `practical`
- `stressed`

**Trigger**

A companion starts studying a corpse.

### `tales.open`

Available since API 1.0.

**Owner**

`Tales`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `practical`

**Placeholders**

- `%1` — the story title

**Trigger**

A companion opens a story about a fight or narrow escape.

### `voice.expedition.drive_home`

Available since API 1.0.

**Owner**

`WorkVoiceLines`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `low`
- `practical`

**Trigger**

The squad starts its return leg by car.

### `voice.expedition.drive_out`

Available since API 1.0.

**Owner**

`WorkVoiceLines`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `low`
- `practical`
- `stressed`

**Trigger**

The squad starts the outbound leg by car.

### `voice.expedition.park_site`

Available since API 1.0.

**Owner**

`WorkVoiceLines`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `practical`

**Trigger**

The squad parks at the expedition site.

### `voice.expedition.turn_home.danger`

Available since API 1.0.

**Owner**

`WorkVoiceLines`

**Voices**

- `brave`
- `caring`
- `common`

**Trigger**

The squad turns back due to danger.

### `voice.expedition.turn_home.done`

Available since API 1.0.

**Owner**

`WorkVoiceLines`

**Voices**

- `brave`
- `cautious`
- `common`

**Trigger**

The squad turns back after completing its task.

### `voice.expedition.turn_home.full`

Available since API 1.0.

**Owner**

`WorkVoiceLines`

**Voices**

- `common`
- `practical`

**Trigger**

The squad turns back after filling its available storage.

### `voice.expedition.turn_home.radio`

Available since API 1.0.

**Owner**

`WorkVoiceLines`

**Voices**

- `common`

**Trigger**

The squad turns back after a radio order.

### `voice.job.done.dressings`

Available since API 1.0.

**Owner**

`WorkVoiceLines`

**Voices**

- `common`

**Trigger**

A companion finishes a dressing job.

### `voice.job.done.store`

Available since API 1.0.

**Owner**

`WorkVoiceLines`

**Voices**

- `common`
- `practical`

**Trigger**

A companion finishes storing camp supplies.

### `voice.job.start.dressings`

Available since API 1.0.

**Owner**

`WorkVoiceLines`

**Voices**

- `common`

**Trigger**

A companion starts a dressing job.

### `voice.job.start.store`

Available since API 1.0.

**Owner**

`WorkVoiceLines`

**Voices**

- `caring`
- `common`
- `low`
- `practical`

**Trigger**

A companion starts storing camp supplies.

### `voice.wood.chop`

Available since API 1.0.

**Owner**

`WorkVoiceLines`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `low`
- `practical`
- `stressed`

**Trigger**

The woodcutter starts chopping a tree.

### `voice.wood.load`

Available since API 1.0.

**Owner**

`WorkVoiceLines`

**Voices**

- `brave`
- `common`
- `practical`

**Trigger**

A companion loads wood for the expedition.

### `voice.wood.timber`

Available since API 1.0.

**Owner**

`WorkVoiceLines`

**Voices**

- `brave`
- `caring`
- `cautious`
- `common`
- `low`
- `practical`

**Trigger**

A tree falls during woodcutting.

## Events

### `activity.finished`

Available since API 1.1.

**Payload**

- `companion`
- `kind`
- `outcome`

**Fields**

- `companion` — companion ID
- `kind` — ActivityId or exact namespaced add-on activity ID
- `outcome` — WorkOutcome

### `activity.started`

Available since API 1.1.

**Payload**

- `companion`
- `kind`

**Fields**

- `companion` — companion ID
- `kind` — ActivityId or exact namespaced add-on activity ID

### `clear.finished`

Available since API 1.4.

**Payload**

- `handle`
- `outcome`
- `reason`
- `removed`
- `left`

**Fields**

- `handle` — string, owner-scoped handle
- `left` — whole number left
- `outcome` — ClearOutcome other than pending
- `reason` — optional string
- `removed` — whole number removed

**Optional**

- `reason`

**Audience**

`owner`

**Detail**

Reports a clear's ending and counts.

### `companion.died`

Available since API 1.0.

**Additions**

- `cause` — API 1.3 optional zombified cause

**Fields**

- `at` — real-time milliseconds
- `companion` — companion ID

### `companion.left`

Available since API 1.0.

**Additions**

- `source` — API 1.3 origin add-on ID or builtin

**Fields**

- `at` — real-time milliseconds
- `companion` — companion ID
- `reason` — departure reason

**Detail**

A companion's death is followed by this event with reason retired once removal commits.

### `companion.recruited`

Available since API 1.0.

**Additions**

- `key` — API 1.3 optional local Name
- `source` — API 1.3 origin add-on ID or builtin

**Fields**

- `at` — real-time milliseconds
- `companion` — companion ID

### `dialogue.closed`

Available since API 1.4.

**Payload**

- `id`
- `name`
- `reason`

**Fields**

- `id` — string, stable person ID
- `name` — Name
- `reason` — DialogueCloseReason

**Audience**

`owner`

**Detail**

Reports why a conversation closed.

### `escort.finished`

Available since API 1.4.

**Payload**

- `id`
- `handle`
- `outcome`
- `reason`
- `talk`
- `talkReason`

**Fields**

- `handle` — string, owner-scoped handle
- `id` — string, stable person ID
- `outcome` — EscortOutcome other than pending
- `reason` — optional string
- `talk` — optional StopTalk
- `talkReason` — optional string, present only when skipped

**Optional**

- `reason`
- `talk`
- `talkReason`

**Audience**

`owner`

**Detail**

Reports the end after the person is released. A missing owner ends the escort quietly.

### `folk.met`

Available since API 1.2.

**Payload**

- `folk`

**Additions**

- `person` — API 1.3 optional exact add-on Folk member ID

**Fields**

- `folk` — builtin for stock Strange Folk or the exact namespaced add-on Folk ID

**Detail**

Queued once when a Strange Folk group is first discovered through contact.

### `folk.recruited`

Available since API 1.2.

**Payload**

- `folk`
- `companion`

**Fields**

- `companion` — committed companion ID
- `folk` — builtin for stock Strange Folk or the exact namespaced add-on Folk ID

**Detail**

Queued after companion.recruited when a Strange Folk companion joins permanently.

### `game.ready`

Available since API 1.0.

**Fields added in 1.4**

- `firstLoad` — boolean, first recorded load of this add-on in the world
- `worldAgeHours` — optional number, engine world age in game hours

**API 1.4 behavior**

World state and saved add-on data are available. The save keeps a bounded list of up to 256 seen add-ons.

**Detail**

The payload is an empty table.

### `inventory.transferred`

Available since API 1.4.

**Payload**

- `id`
- `receipt`
- `toPerson`
- `toPlayer`

**Fields**

- `id` — string, stable person ID
- `receipt` — Name
- `toPerson` — string[] of exact types
- `toPlayer` — list of exact types or NoteReference entries

**Audience**

`owner`

**Detail**

Reports a committed exchange once. Checking or repeating a receipt does not publish it again.

### `job.finished`

Available since API 1.1.

**Payload**

- `companion`
- `kind`
- `job`
- `outcome`

**Fields**

- `companion` — companion ID
- `job` — stable camp job ID
- `kind` — JobKind or exact namespaced add-on job ID
- `outcome` — WorkOutcome

### `job.started`

Available since API 1.1.

**Payload**

- `companion`
- `kind`
- `job`

**Fields**

- `companion` — companion ID
- `job` — stable camp job ID
- `kind` — JobKind or exact namespaced add-on job ID

### `move.finished`

Available since API 1.4.

**Payload**

- `id`
- `handle`
- `outcome`
- `reason`

**Fields**

- `handle` — string, owner-scoped handle
- `id` — string, stable person ID
- `outcome` — MoveOutcome other than pending
- `reason` — optional string

**Optional**

- `reason`

**Audience**

`owner`

**Detail**

Reports a move's terminal state after it can be read.

### `move.reached`

Available since API 1.4.

**Payload**

- `id`
- `handle`
- `point`
- `round`
- `talk`
- `talkReason`

**Fields**

- `handle` — string, owner-scoped handle
- `id` — string, stable person ID
- `point` — whole point index, 1 to 16
- `round` — whole loop round, starting at 1
- `talk` — optional StopTalk
- `talkReason` — optional string, present only when skipped

**Optional**

- `talk`
- `talkReason`

**Audience**

`owner`

**Detail**

Reports arrival at a route stop after attempting its talk.

### `note.read`

Available since API 1.4.

**Payload**

- `name`
- `gameHour`

**Fields**

- `gameHour` — number, world age in hours
- `name` — Name

**Audience**

`owner`

**Detail**

Reports the first reading of a note in this world. Use notes.readAt to recover after a missed event.

### `order.changed`

Available since API 1.0.

**Fields**

- `companion` — companion ID
- `order` — new order
- `previous` — previous order or nil
- `serial` — order change sequence number

**Projection**

`API 1.3 includes exact add-on order IDs. Earlier handlers receive other for those orders.`

### `person.died`

Available since API 1.3.

**Payload**

- `id`
- `key`
- `source`
- `at`

**Optional**

- `key`

**Fields**

- `at` — real-time milliseconds
- `id` — exact person ID
- `key` — optional local Name
- `source` — creating add-on ID

### `person.left`

Available since API 1.3.

**Payload**

- `id`
- `key`
- `source`
- `reason`
- `at`

**Optional**

- `key`

**Fields**

- `at` — real-time milliseconds
- `id` — exact person ID
- `key` — optional local Name
- `reason` — stay_ended or addon_missing
- `source` — creating add-on ID

### `place.entered`

Available since API 1.4.

**Payload**

- `handle`
- `x`
- `y`
- `z`

**Fields**

- `handle` — string, owner-scoped handle
- `x` — whole map x coordinate
- `y` — whole map y coordinate
- `z` — whole map level

**Audience**

`owner`

**Detail**

Reports entry to a watched area.

### `place.found`

Available since API 1.4.

**Payload**

- `name`
- `x`
- `y`
- `z`
- `gameHour`

**Fields**

- `gameHour` — number, world age in hours
- `name` — Name
- `x` — whole map x coordinate
- `y` — whole map y coordinate
- `z` — whole map level

**Audience**

`owner`

**Detail**

Reports the first sighting within six metres of a prepared note, item or body square, including the saved square of a body omitted in a world without zombies. Blood squares count when there are no note, item or body squares to find. It is checked about once a second. Read places.prepareStatus after a missed event or reload.

### `quest.dropped`

Available since API 1.4.

**Payload**

- `name`

**Fields**

- `name` — Name

**Audience**

`owner`

**Detail**

Reports that the player confirmed letting go of an entry. Read it back with state dropped.

### `relationship.changed`

Available since API 1.4.

**Payload**

- `id`
- `trust`
- `bond`
- `tier`

**Fields**

- `bond` — number
- `id` — string, stable person ID
- `tier` — string
- `trust` — number

**Detail**

Reports committed changes to a recruited companion's relationship.

### `scenario.started`

Available since API 1.4.

**Payload**

- `name`
- `people`

**Fields**

- `name` — Name
- `people` — ScenarioArrival[] in definition order

**Audience**

`owner`

**Detail**

Reports once after the chosen story's arrivals settle. If the owner is absent when they settle it is told when it returns.

### `scene.finished`

Available since API 1.4.

**Payload**

- `handle`
- `outcome`
- `reason`
- `beat`

**Fields**

- `beat` — whole number from 0 to 32, last beat played
- `handle` — string, owner-scoped handle
- `outcome` — SceneOutcome other than pending
- `reason` — optional interruption reason

**Optional**

- `reason`

**Audience**

`owner`

**Detail**

Queued after the ending is readable and before the callback. A disabled add-on's scene ends quietly.

### `spawn.finished`

Available since API 1.3.

**Payload**

- `request`
- `key`
- `source`
- `how`
- `recruited`
- `outcome`
- `id`
- `reason`

**Optional**

- `key`
- `id`
- `reason`

**Fields**

- `how` — appear or walk_in
- `id` — exact person ID on success
- `key` — optional local Name
- `outcome` — spawned or failed
- `reason` — stable reason on failure
- `recruited` — boolean
- `request` — durable request handle
- `source` — creating add-on ID

**Detail**

Queued once after an accepted request reaches its terminal result.

### `standoff.finished`

Available since API 1.4.

**Payload**

- `handle`
- `outcome`
- `reason`
- `people`
- `items`

**Fields**

- `handle` — string, owner-scoped handle
- `items` — ItemCount[] of paid goods
- `outcome` — StandoffOutcome other than pending
- `people` — string[] of robber IDs
- `reason` — optional string

**Optional**

- `reason`

**Audience**

`owner`

**Detail**

Reports the scene's outcome when decided.

### `trip.departed`

Available since API 1.0.

**Payload**

- `trip`
- `kind`
- `members`
- `category`

**Optional**

- `category`

**Fields**

- `category` — optional exact namespaced add-on Search category, added in API 1.2
- `kind` — expedition kind
- `members` — array of companion IDs
- `trip` — trip ID

**Detail**

An add-on Search reports kind search and includes its category. Stock trips omit category.

### `trip.returned`

Available since API 1.0.

**Payload**

- `trip`
- `kind`
- `members`
- `outcome`
- `category`

**Optional**

- `category`

**Fields**

- `category` — optional exact namespaced add-on Search category, added in API 1.2
- `kind` — expedition kind
- `members` — array of companion IDs
- `outcome` — return outcome
- `trip` — trip ID

**Detail**

An add-on Search keeps the departed kind and category when it returns, including after removal of the add-on. Stock trips omit category.

## Snapshot

### `ActivityId`

Available since API 1.0.

**Values**

- `idle`
- `following`
- `guarding`
- `moving`
- `working`
- `scavenging`
- `resting`
- `personal_care`
- `social`
- `combat`
- `vehicle`
- `away`
- `unavailable`
- `other`

### `CampSnapshot`

Available since API 1.1.

**Fields**

- `active` — boolean
- `areas` — CampArea[]
- `center` — CampPoint
- `id` — stable camp ID
- `outdoorWorkAllowed` — boolean, from the active camp policy at the current game hour
- `residents` — CampResident[] sorted by companion ID

### `CompanionSnapshot`

Available since API 1.0.

**Fields added in 1.4**

- `relationship` — optional RelationshipSnapshot for a recruited companion

**Additions**

- `key` — API 1.3 optional local Name
- `mood` — API 1.3 observed mood
- `needs` — API 1.3 observed need bands
- `personality` — API 1.3 Personality
- `role` — API 1.3 optional camp role
- `skills` — API 1.3 positive observed perk levels
- `source` — API 1.3 origin add-on ID or builtin

**Detail**

inVehicle is omitted while the companion is unavailable or their actor details are private.

**Fields**

- `activity` — ActivityId
- `alive` — boolean or nil when unavailable
- `health` — HealthBand or nil when unavailable
- `id` — stable companion ID
- `inVehicle` — boolean
- `name` — string
- `nickname` — string or nil
- `onTrip` — boolean
- `order` — OrderId
- `x` — number or nil
- `y` — number or nil
- `z` — number or nil

### `HealthBand`

Available since API 1.0.

**Values**

- `fine (90% or more)`
- `hurt (60% to under 90%)`
- `badly_hurt (30% to under 60%)`
- `critical (under 30%)`

### `OrderId`

Available since API 1.0.

**Values**

- `base_duty`
- `check_room`
- `dismissed`
- `expedition`
- `faction_duty`
- `follow`
- `going_home`
- `guard`
- `interact`
- `move_to`
- `regroup`
- `retreat`
- `stay`
- `unavailable`
- `wander`
- `work`
- `other`
